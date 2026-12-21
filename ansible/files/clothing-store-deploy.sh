#!/bin/bash

set -Eeuo pipefail
umask 077

export PATH=/usr/sbin:/usr/bin:/sbin:/bin

export HOME=/root
export LANG=C.UTF-8
export LC_ALL=C.UTF-8

unset BASH_ENV ENV CDPATH
unset PYTHONPATH PYTHONHOME
unset HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY
unset http_proxy https_proxy all_proxy no_proxy

DEPLOYMENT_DIR="/opt/clothing-store"
ENV_FILE="$DEPLOYMENT_DIR/.env.production"
COMPOSE_FILE="$DEPLOYMENT_DIR/docker-compose.prod.yml"
LOCK_FILE="$DEPLOYMENT_DIR/.deployment.lock"
BACKUP_DIR="$DEPLOYMENT_DIR/backups"
RELEASE_DIR="$DEPLOYMENT_DIR/releases"
PUBLIC_URL="https://13.233.214.136"
HEALTH_TIMEOUT=180

MIN_DISK_KB=$((3 * 1024 * 1024))

FRONTEND_PATTERN='^silunij/clothing-store-frontend:build-([1-9][0-9]*)@sha256:[a-f0-9]{64}$'
BACKEND_PATTERN='^silunij/clothing-store-backend:build-([1-9][0-9]*)@sha256:[a-f0-9]{64}$'

log() {
    printf '[%s] %s\n' \
        "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*"
}

fail() {
    log "ERROR: $*" >&2
    exit 1
}


docker_cli() {
    /usr/bin/env -i \
        PATH=/usr/sbin:/usr/bin:/sbin:/bin \
        HOME=/root \
        USER=root \
        LOGNAME=root \
        LANG=C.UTF-8 \
        /usr/bin/docker "$@"
}

compose() {
    docker_cli compose \
        --project-directory "$DEPLOYMENT_DIR" \
        --env-file "$ENV_FILE" \
        -f "$COMPOSE_FILE" "$@"
}

validate_images() {
    local frontend="$1"
    local backend="$2"
    local frontend_build
    local backend_build

    if [[ "$frontend" =~ $FRONTEND_PATTERN ]]; then
        frontend_build="${BASH_REMATCH[1]}"
    else
        fail "Invalid frontend image reference."
    fi

    if [[ "$backend" =~ $BACKEND_PATTERN ]]; then
        backend_build="${BASH_REMATCH[1]}"
    else
        fail "Invalid backend image reference."
    fi

    [[ "$frontend_build" == "$backend_build" ]] \
        || fail "Frontend and backend build numbers must match."

    log "Image references validated for build-$frontend_build."
}

check_protected_files() {
    [[ -d "$DEPLOYMENT_DIR" ]] \
        || fail "Deployment directory is missing."

    [[ -f "$ENV_FILE" && ! -L "$ENV_FILE" ]] \
        || fail "Production environment file is missing or invalid."

    [[ -f "$COMPOSE_FILE" && ! -L "$COMPOSE_FILE" ]] \
        || fail "Production Compose file is missing or invalid."

    [[ "$(stat -c '%U:%G:%a' "$DEPLOYMENT_DIR")" == "root:root:750" ]] \
        || fail "Deployment directory permissions are incorrect."

    [[ "$(stat -c '%U:%G:%a' "$ENV_FILE")" == "root:root:600" ]] \
        || fail "Production environment permissions are incorrect."

    [[ "$(stat -c '%U:%G:%a' "$COMPOSE_FILE")" == "root:root:644" ]] \
        || fail "Production Compose file permissions are incorrect."

    log "Protected file permissions verified."
}

check_disk_space() {
    local available_kb

    available_kb="$(df -Pk "$DEPLOYMENT_DIR" |
        awk 'NR == 2 {print $4}')"

    [[ "$available_kb" =~ ^[0-9]+$ ]] \
        || fail "Unable to determine available disk space."

    (( available_kb >= MIN_DISK_KB )) \
        || fail "Less than 3 GiB of disk space is available."

    log "Available disk space: $((available_kb / 1024)) MiB."
}

check_compose_configuration() {
    local services

    compose config --quiet >/dev/null 2>&1 \
        || fail "Production Compose configuration is invalid."

    services="$(compose config --services | sort)"

    [[ "$services" == $'backend\ndb\nfrontend' ]] \
        || fail "Unexpected production Compose services."

    log "Production Compose configuration verified."
}

check_container_health() {
    local container="$1"
    local status

    status="$(docker_cli inspect \
        --type container \
        --format '{{.State.Health.Status}}' \
        "$container")" \
        || fail "Unable to inspect $container."

    [[ "$status" == "healthy" ]] \
        || fail "$container is not healthy."

    log "$container is healthy."
}


verify_running_application_images() {
    local frontend
    local backend

    frontend="$(grep '^FRONTEND_IMAGE=' "$ENV_FILE" |
        cut -d= -f2-)" || return 1

    backend="$(grep '^BACKEND_IMAGE=' "$ENV_FILE" |
        cut -d= -f2-)" || return 1

    check_running_image \
        "clothing-store-prod-frontend" \
        "$frontend" || return 1

    check_running_image \
        "clothing-store-prod-backend" \
        "$backend" || return 1

    log "All running application image identities verified."

    return 0
}


check_running_image() {
    local container="$1"
    local expected_image="$2"
    local expected_id
    local actual_id
    local configured_image

    expected_id="$(docker_cli image inspect \
        --format '{{.Id}}' \
        "$expected_image")" || return 1

    actual_id="$(docker_cli container inspect \
        --format '{{.Image}}' \
        "$container")" || return 1

    configured_image="$(docker_cli container inspect \
        --format '{{.Config.Image}}' \
        "$container")" || return 1

    if [[ "$configured_image" != "$expected_image" ]]; then
        log "Configured image mismatch: $container"
        return 1
    fi

    if [[ "$actual_id" != "$expected_id" ]]; then
        log "Running image ID mismatch: $container"
        return 1
    fi

    log "Running image identity verified: $container"

    return 0
}


check_current_production() {
    local current_frontend
    local current_backend

    current_frontend="$(grep '^FRONTEND_IMAGE=' "$ENV_FILE" |
        cut -d= -f2-)"

    current_backend="$(grep '^BACKEND_IMAGE=' "$ENV_FILE" |
        cut -d= -f2-)"

    validate_images "$current_frontend" "$current_backend"

    log "Current frontend: $current_frontend"
    log "Current backend: $current_backend"

    check_container_health "clothing-store-prod-db"
    check_container_health "clothing-store-prod-backend"
    check_container_health "clothing-store-prod-frontend"

    verify_running_application_images \
    || fail "Running application images do not match production configuration."

}


create_database_backup() (
    local backup_workdir
    local backup_name
    local final_backup
    local timestamp

    log "Starting pre-deployment MongoDB backup."

    check_container_health "clothing-store-prod-db"

    [[ ! -L "$BACKUP_DIR" ]] \
        || fail "Backup directory must not be a symbolic link."

    install -d \
        -o root -g root -m 0700 \
        "$BACKUP_DIR"

    [[ "$(stat -c '%U:%G:%a' "$BACKUP_DIR")" == "root:root:700" ]] \
        || fail "Backup directory permissions are incorrect."

    timestamp="$(date -u '+%Y%m%dT%H%M%SZ')"

    backup_workdir="$(mktemp -d \
        "$BACKUP_DIR/.incomplete-${timestamp}.XXXXXX")"

    trap 'rm -f -- "$backup_workdir/clothingstore.archive.gz" \
        "$backup_workdir/SHA256SUMS"; \
        rmdir -- "$backup_workdir" 2>/dev/null || true' EXIT

    log "Creating compressed database archive."

    if ! docker_cli exec clothing-store-prod-db \
        /bin/sh -c '
            set -eu

            exec mongodump \
                --host 127.0.0.1 \
                --port 27017 \
                --username "$MONGO_APP_USERNAME" \
                --password "$MONGO_APP_PASSWORD" \
                --authenticationDatabase clothingstore \
                --db clothingstore \
                --archive \
                --gzip
        ' > "$backup_workdir/clothingstore.archive.gz" 2>/dev/null
    then
        fail "MongoDB backup failed. Deployment aborted."
    fi

    [[ -s "$backup_workdir/clothingstore.archive.gz" ]] \
        || fail "Database backup archive is empty."

    gzip -t "$backup_workdir/clothingstore.archive.gz" \
        || fail "Database backup compression validation failed."

    log "Compressed archive integrity verified."

    (
        cd "$backup_workdir"

        sha256sum clothingstore.archive.gz > SHA256SUMS

        sha256sum -c SHA256SUMS
    ) || fail "Database backup checksum verification failed."

    chmod 0600 \
        "$backup_workdir/clothingstore.archive.gz" \
        "$backup_workdir/SHA256SUMS"

    backup_name="${backup_workdir##*/}"
    backup_name="${backup_name#.incomplete-}"

    final_backup="$BACKUP_DIR/predeploy-$backup_name"

    [[ ! -e "$final_backup" ]] \
        || fail "Backup destination already exists."

    mv -T -- "$backup_workdir" "$final_backup"

    trap - EXIT

    log "Database backup completed successfully."
    log "Backup directory: $final_backup"
    log "Archive size: $(du -h "$final_backup/clothingstore.archive.gz" | cut -f1)"
)


check_local_image() {
    local image="$1"
    local image_id
    local platform

    image_id="$(docker_cli image inspect \
        --format '{{.Id}}' "$image")" \
        || fail "Required image is not available locally."

    platform="$(docker_cli image inspect \
        --format '{{.Os}}/{{.Architecture}}' "$image")" \
        || fail "Unable to inspect image platform."

    [[ "$platform" == "linux/amd64" ]] \
        || fail "Image platform must be linux/amd64."

    log "Image verified: $image"
    log "Image ID: $image_id"
    log "Platform: $platform"
}


prepare_application_images() {
    local frontend="$1"
    local backend="$2"

    log "Starting application image preparation."

    validate_images "$frontend" "$backend"

    check_disk_space

    log "Pulling requested frontend image."

    docker_cli pull \
        --platform linux/amd64 \
        "$frontend" \
        || fail "Frontend image pull failed."

    check_local_image "$frontend"

    check_disk_space

    log "Pulling requested backend image."

    docker_cli pull \
        --platform linux/amd64 \
        "$backend" \
        || fail "Backend image pull failed."

    check_local_image "$backend"

    check_disk_space

    log "Application image preparation completed."
}


update_production_images() {
    local frontend="$1"
    local backend="$2"

    validate_images "$frontend" "$backend"

    /usr/bin/python3 - "$ENV_FILE" "$frontend" "$backend" <<'PY'
import os
import sys
import tempfile
from pathlib import Path

env_file = Path(sys.argv[1])
frontend = sys.argv[2]
backend = sys.argv[3]

replacements = {
    "FRONTEND_IMAGE": frontend,
    "BACKEND_IMAGE": backend,
}

original = env_file.read_bytes()
lines = original.splitlines(keepends=True)

counts = {key: 0 for key in replacements}
updated_lines = []

for line in lines:
    for key, value in replacements.items():
        prefix = (key + "=").encode()

        if line.startswith(prefix):
            counts[key] += 1
            line = (key + "=" + value + "\n").encode()
            break

    updated_lines.append(line)

if any(count != 1 for count in counts.values()):
    raise SystemExit(
        "Expected exactly one frontend and backend image reference."
    )

fd, temporary_path = tempfile.mkstemp(
    prefix=".env.production.",
    dir=env_file.parent,
)

try:
    with os.fdopen(fd, "wb") as temporary_file:
        temporary_file.write(b"".join(updated_lines))
        temporary_file.flush()
        os.fsync(temporary_file.fileno())

    os.chmod(temporary_path, 0o600)
    os.chown(temporary_path, 0, 0)

    os.replace(temporary_path, env_file)

finally:
    if os.path.exists(temporary_path):
        os.unlink(temporary_path)
PY
}


verify_application_health() {
    local container
    local status

    log "Verifying application container health."

    for container in \
        clothing-store-prod-db \
        clothing-store-prod-backend \
        clothing-store-prod-frontend
    do
        status="$(docker_cli inspect \
            --type container \
            --format '{{.State.Health.Status}}' \
            "$container")" || return 1

        if [[ "$status" != "healthy" ]]; then
            log "Health check failed: $container"
            return 1
        fi

        log "$container is healthy."
    done

    log "Checking internal frontend."

    curl --fail --silent --show-error \
        --connect-timeout 5 \
        --max-time 15 \
        --retry 3 \
        --retry-delay 2 \
        http://127.0.0.1:3000/ \
        > /dev/null || return 1

    log "Checking production HTTPS website."

    curl --fail --silent --show-error \
        --connect-timeout 5 \
        --max-time 15 \
        --retry 3 \
        --retry-delay 2 \
        --resolve "13.233.214.136:443:127.0.0.1" \
        "$PUBLIC_URL/" \
        > /dev/null || return 1

    log "Checking production product API."

    curl --fail --silent --show-error \
        --connect-timeout 5 \
        --max-time 15 \
        --retry 3 \
        --retry-delay 2 \
        --resolve "13.233.214.136:443:127.0.0.1" \
        "$PUBLIC_URL/api/products" |
        /usr/bin/python3 -c '
import json
import sys

products = json.load(sys.stdin)

if not isinstance(products, list) or not products:
    raise SystemExit("Product API returned unexpected or empty data.")

print(f"Product API verified: {len(products)} products.")
' || return 1

verify_running_application_images || return 1

log "All application health checks passed."

return 0
}


replace_application_containers() {
    log "Recreating backend container."

    compose up -d \
        --no-deps \
        --no-build \
        --pull never \
        --force-recreate \
        --wait \
        --wait-timeout "$HEALTH_TIMEOUT" \
        backend || return 1

    log "Recreating frontend container."

    compose up -d \
        --no-deps \
        --no-build \
        --pull never \
        --force-recreate \
        --wait \
        --wait-timeout "$HEALTH_TIMEOUT" \
        frontend || return 1

    return 0
}


rollback_application() {
    local release="$1"
    local temporary_env

    log "Starting automatic application rollback."

    temporary_env="$(mktemp \
        "$DEPLOYMENT_DIR/.env.rollback.XXXXXX")" \
        || return 1

    if ! install -o root -g root -m 0600 \
        "$release/previous.env" "$temporary_env"
    then
        rm -f -- "$temporary_env"
        return 1
    fi

    if ! mv -T -- "$temporary_env" "$ENV_FILE"; then
        rm -f -- "$temporary_env"
        return 1
    fi

    log "Previous production environment restored."

    compose config --quiet >/dev/null 2>&1 \
        || return 1

    replace_application_containers \
        || return 1

    verify_application_health \
        || return 1

    log "Automatic application rollback completed successfully."

    return 0
}


deploy_application() {
    local frontend="$1"
    local backend="$2"
    local previous_frontend
    local previous_backend
    local previous_db_id
    local release

    previous_frontend="$(grep '^FRONTEND_IMAGE=' \
        "$ENV_FILE" | cut -d= -f2-)"

    previous_backend="$(grep '^BACKEND_IMAGE=' \
        "$ENV_FILE" | cut -d= -f2-)"

    if [[ "$frontend" == "$previous_frontend" &&
          "$backend" == "$previous_backend" ]]; then

        verify_application_health \
            || fail "Current application health verification failed."

        log "Requested application version is already deployed."
        return 0
    fi

    log "Verifying rollback images."

    check_local_image "$previous_frontend"
    check_local_image "$previous_backend"

    prepare_application_images "$frontend" "$backend"

    create_database_backup

    check_disk_space

    previous_db_id="$(docker_cli inspect \
        --format '{{.Id}}' clothing-store-prod-db)"

    [[ ! -L "$RELEASE_DIR" ]] \
        || fail "Release directory must not be a symbolic link."

    install -d -o root -g root -m 0700 "$RELEASE_DIR"

    release="$(mktemp -d \
        "$RELEASE_DIR/release-$(date -u '+%Y%m%dT%H%M%SZ').XXXXXX")"

    install -o root -g root -m 0600 \
        "$ENV_FILE" "$release/previous.env"

    printf '%s\n' "$previous_frontend" \
        > "$release/previous-frontend.txt"

    printf '%s\n' "$previous_backend" \
        > "$release/previous-backend.txt"

    printf '%s\n' "$frontend" \
        > "$release/requested-frontend.txt"

    printf '%s\n' "$backend" \
        > "$release/requested-backend.txt"

    printf '%s\n' "IN_PROGRESS" > "$release/status"

    log "Previous deployment configuration saved."
    log "Release directory: $release"

    if update_production_images "$frontend" "$backend" &&
       compose config --quiet >/dev/null 2>&1 &&
       replace_application_containers &&
       verify_application_health &&
       [[ "$(docker_cli inspect \
           --format '{{.Id}}' clothing-store-prod-db)" \
           == "$previous_db_id" ]]
    then
        printf '%s\n' "SUCCESS" > "$release/status"

        log "MongoDB container identity preserved."
        log "Application deployment completed successfully."

        return 0
    fi

    log "Deployment failed. Attempting rollback."

    if rollback_application "$release"; then
        printf '%s\n' "ROLLED_BACK" > "$release/status"

        fail "Deployment failed; previous application restored."
    else
        printf '%s\n' "ROLLBACK_FAILED" > "$release/status"

        fail "Automatic rollback failed. Manual recovery required."
    fi
}



main() {
    [[ "$EUID" -eq 0 ]] \
        || fail "This script must run as root."

    [[ "$#" -eq 3 ]] \
        || fail "Usage: clothing-store-deploy {--check|--backup-only|--prepare-only|--deploy} FRONTEND_IMAGE BACKEND_IMAGE"

    local mode="$1"
    local new_frontend="$2"
    local new_backend="$3"

    case "$mode" in
        --check|--backup-only|--prepare-only|--deploy)
            ;;
        *)
            fail "Unsupported deployment mode."
            ;;
    esac

    log "Starting deployment preflight checks."

    validate_images "$new_frontend" "$new_backend"

    check_protected_files

    cd "$DEPLOYMENT_DIR"

    exec 9>"$LOCK_FILE"

    flock -n 9 \
        || fail "Another deployment operation is already running."

    log "Deployment lock acquired."

    check_disk_space
    check_compose_configuration
    check_current_production

    log "Requested frontend: $new_frontend"
    log "Requested backend: $new_backend"

    log "All deployment preflight checks passed."

    case "$mode" in
        --check)
            ;;

        --backup-only)
            create_database_backup

            log "Backup-only operation completed successfully."
            ;;

        --prepare-only)
            prepare_application_images \
                "$new_frontend" \
                "$new_backend"

            log "Prepare-only operation completed successfully."
            ;;

        --deploy)
            deploy_application \
                "$new_frontend" \
                "$new_backend"

            return 0
            ;;
    esac

    log "No application containers or database data were modified."
}

main "$@"

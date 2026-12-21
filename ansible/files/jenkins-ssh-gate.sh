#!/bin/bash

set -Eeuo pipefail

export PATH=/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C

COMMAND="${SSH_ORIGINAL_COMMAND:-}"

FRONTEND_PATTERN='^silunij/clothing-store-frontend:build-([1-9][0-9]*)@sha256:[a-f0-9]{64}$'
BACKEND_PATTERN='^silunij/clothing-store-backend:build-([1-9][0-9]*)@sha256:[a-f0-9]{64}$'

deny() {
    printf '%s\n' "Command not permitted." >&2
    exit 1
}

if [[ "$COMMAND" == "check" ]]; then
    printf '%s\n' "Jenkins deployment SSH connection successful."
    exit 0
fi

COMMAND_PATTERN='^deploy ([^[:space:]]+) ([^[:space:]]+)$'

if [[ "$COMMAND" =~ $COMMAND_PATTERN ]]; then
    frontend="${BASH_REMATCH[1]}"
    backend="${BASH_REMATCH[2]}"
else
    deny
fi

if [[ "$frontend" =~ $FRONTEND_PATTERN ]]; then
    frontend_build="${BASH_REMATCH[1]}"
else
    deny
fi

if [[ "$backend" =~ $BACKEND_PATTERN ]]; then
    backend_build="${BASH_REMATCH[1]}"
else
    deny
fi

[[ "$frontend_build" == "$backend_build" ]] || deny

printf '%s\n' "Deployment request validated by SSH command gate."

exec /usr/bin/sudo -n \
    /usr/local/sbin/clothing-store-deploy \
    --deploy "$frontend" "$backend" </dev/null

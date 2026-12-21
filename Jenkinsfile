pipeline {
    agent any

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        timestamps()
        timeout(time: 30, unit: 'MINUTES')
        disableRestartFromStage()
    }

    environment {
        FRONTEND_IMAGE = 'silunij/clothing-store-frontend'
        BACKEND_IMAGE = 'silunij/clothing-store-backend'

        EC2_HOST = '13.233.214.136'
        EC2_USER = 'clothing-deploy'
        KNOWN_HOSTS = '/etc/jenkins/clothing-store/known_hosts'
    }

    stages {
        stage('Checkout Source Code') {
            steps {
                checkout scm
            }
        }

        stage('Verify Environment') {
            steps {
                sh '''
                    set -eu

                    git --version
                    docker --version
                    docker compose version
                    docker buildx version
                    docker info --format '{{.ServerVersion}}'

                    python3 --version

                    command -v ssh
                    command -v ssh-agent
                    command -v ssh-add
                    command -v curl

                    test -r "$KNOWN_HOSTS"

                    test -f clothing-store/client/Dockerfile
                    test -f clothing-store/server/Dockerfile
                    test -f clothing-store/docker-compose.yml

                    echo "Build and deployment environment verified."
                '''
            }
        }

        stage('Build Frontend Image') {
            steps {
                sh '''
                    set -eu

                    docker build \
                        --platform linux/amd64 \
                        -t "$FRONTEND_IMAGE:build-$BUILD_NUMBER" \
                        clothing-store/client
                '''
            }
        }

        stage('Build Backend Image') {
            steps {
                sh '''
                    set -eu

                    docker build \
                        --platform linux/amd64 \
                        -t "$BACKEND_IMAGE:build-$BUILD_NUMBER" \
                        clothing-store/server
                '''
            }
        }

        stage('Verify Images') {
            steps {
                sh '''
                    set -eu

                    docker image inspect "$FRONTEND_IMAGE:build-$BUILD_NUMBER" \
                        --format '{{.Id}}'

                    docker image inspect "$BACKEND_IMAGE:build-$BUILD_NUMBER" \
                        --format '{{.Id}}'

                    docker run --rm --entrypoint sh \
                        "$FRONTEND_IMAGE:build-$BUILD_NUMBER" \
                        -c 'test -s /usr/share/nginx/html/index.html'

                    docker run --rm --entrypoint sh \
                        "$BACKEND_IMAGE:build-$BUILD_NUMBER" \
                        -c 'node --check src/server.js'
                '''
            }
        }

        stage('Push Images to Docker Hub') {
            steps {
                withCredentials([
                    usernamePassword(
                        credentialsId: 'dockerhub-credentials',
                        usernameVariable: 'DOCKERHUB_USERNAME',
                        passwordVariable: 'DOCKERHUB_TOKEN'
                    )
                ]) {
                    sh '''
                        set +x
                        set -eu
                        umask 077

                        export DOCKER_CONFIG="$(mktemp -d)"

                        trap 'docker logout >/dev/null 2>&1 || true; rm -rf -- "$DOCKER_CONFIG"' EXIT

                        printf '%s' "$DOCKERHUB_TOKEN" |
                            docker login \
                                --username "$DOCKERHUB_USERNAME" \
                                --password-stdin

                        TAG="build-$BUILD_NUMBER"

                        push_and_record_digest() {
                            IMAGE_REF="$1"
                            LOG_FILE="$2"
                            DIGEST_FILE="$3"

                            if docker push "$IMAGE_REF" \
                                > "$LOG_FILE" 2>&1
                            then
                                cat "$LOG_FILE"
                            else
                                cat "$LOG_FILE"
                                return 1
                            fi

                            DIGEST="$(awk \
                                -v tag="$TAG:" \
                                '$1 == tag && $2 == "digest:" {print $3}' \
                                "$LOG_FILE")"

                            if ! printf '%s' "$DIGEST" |
                                grep -Eq '^sha256:[a-f0-9]{64}$'
                            then
                                echo "Unable to determine pushed image digest."
                                return 1
                            fi

                            printf '%s' "$DIGEST" > "$DIGEST_FILE"
                        }

                        push_and_record_digest \
                            "$FRONTEND_IMAGE:$TAG" \
                            "$DOCKER_CONFIG/frontend-push.log" \
                            frontend-pushed-digest.txt

                        push_and_record_digest \
                            "$BACKEND_IMAGE:$TAG" \
                            "$DOCKER_CONFIG/backend-push.log" \
                            backend-pushed-digest.txt

                        echo "Both application images pushed successfully."
                    '''
                }
            }
        }

        stage('Resolve Published Image Digests') {
            steps {
                sh '''
                    set -eu

                    TAG="build-$BUILD_NUMBER"

                    resolve_digest() {
                        docker buildx imagetools inspect \
                            "$1" \
                            --format '{{json .Manifest}}' |
                            python3 -c '
import json
import re
import sys

manifest = json.load(sys.stdin)
digest = manifest["digest"]

if not re.fullmatch(r"sha256:[a-f0-9]{64}", digest):
    raise SystemExit("Invalid registry image digest.")

platforms = [
    entry.get("platform", {})
    for entry in manifest.get("manifests", [])
]

if not any(
    p.get("os") == "linux" and
    p.get("architecture") == "amd64"
    for p in platforms
):
    raise SystemExit("Linux AMD64 manifest not found.")

print(digest)
'
                    }

                    FRONTEND_DIGEST="$(resolve_digest "$FRONTEND_IMAGE:$TAG")"

                    BACKEND_DIGEST="$(resolve_digest "$BACKEND_IMAGE:$TAG")"

                    test "$FRONTEND_DIGEST" = "$(cat frontend-pushed-digest.txt)"

                    test "$BACKEND_DIGEST" = "$(cat backend-pushed-digest.txt)"

                    printf '%s' \
                        "$FRONTEND_IMAGE:$TAG@$FRONTEND_DIGEST" \
                        > frontend-deployment-ref.txt

                    printf '%s' \
                        "$BACKEND_IMAGE:$TAG@$BACKEND_DIGEST" \
                        > backend-deployment-ref.txt

                    git rev-parse HEAD > deployment-commit.txt

                    echo "Published image digests verified."

                    echo "Frontend deployment reference:"
                    cat frontend-deployment-ref.txt
                    echo

                    echo "Backend deployment reference:"
                    cat backend-deployment-ref.txt
                    echo
                '''

                script {
                    env.FRONTEND_REF = readFile(
                        'frontend-deployment-ref.txt'
                    ).trim()

                    env.BACKEND_REF = readFile(
                        'backend-deployment-ref.txt'
                    ).trim()
                }

                archiveArtifacts(
                    artifacts: '*-deployment-ref.txt,*-pushed-digest.txt,deployment-commit.txt',
                    fingerprint: true
                )
            }
        }

        stage('Verify Deployment SSH Connection') {
            steps {
                sshagent(
                    credentials: ['clothing-store-ec2-deploy']
                ) {
                    sh '''
                        set -eu

                        ssh -T \
                            -o BatchMode=yes \
                            -o StrictHostKeyChecking=yes \
                            -o UserKnownHostsFile="$KNOWN_HOSTS" \
                            -o GlobalKnownHostsFile=/dev/null \
                            -o HostKeyAlgorithms=ssh-ed25519 \
                            -o ConnectTimeout=10 \
                            "$EC2_USER@$EC2_HOST" check
                    '''
                }
            }
        }

        stage('Approve Production Deployment') {
            steps {
                timeout(time: 10, unit: 'MINUTES') {
                    input(
                        message: "Deploy Build #${env.BUILD_NUMBER} to AWS EC2?",
                        ok: 'Deploy to Production'
                    )
                }
            }
        }

        stage('Deploy to AWS EC2') {
            steps {
                sshagent(
                    credentials: ['clothing-store-ec2-deploy']
                ) {
                    sh '''
                        set -eu

                        test -n "$FRONTEND_REF"
                        test -n "$BACKEND_REF"

                        ssh -T \
                            -o BatchMode=yes \
                            -o StrictHostKeyChecking=yes \
                            -o UserKnownHostsFile="$KNOWN_HOSTS" \
                            -o GlobalKnownHostsFile=/dev/null \
                            -o HostKeyAlgorithms=ssh-ed25519 \
                            -o ConnectTimeout=10 \
                            -o ServerAliveInterval=15 \
                            -o ServerAliveCountMax=3 \
                            "$EC2_USER@$EC2_HOST" \
                            "deploy $FRONTEND_REF $BACKEND_REF"
                    '''
                }
            }
        }

        stage('Verify Public Production Website') {
            steps {
                sh '''
                    set -eu

                    curl --fail --silent --show-error \
                        --connect-timeout 10 \
                        --max-time 20 \
                        "https://$EC2_HOST/" \
                        > /dev/null

                    PRODUCTS="$(curl \
                        --fail --silent --show-error \
                        --connect-timeout 10 \
                        --max-time 20 \
                        "https://$EC2_HOST/api/products")"

                    printf '%s' "$PRODUCTS" |
                        python3 -c '
import json
import sys

products = json.load(sys.stdin)

if not isinstance(products, list) or not products:
    raise SystemExit("Product API verification failed.")

print(f"Public product API verified: {len(products)} products.")
'

                    echo "Public HTTPS website verified."
                    echo "Production deployment verification completed."
                '''
            }
        }
    }

    post {
        success {
            echo 'Clothing Store CI/CD pipeline completed successfully.'
        }

        failure {
            echo 'CI/CD pipeline failed. Check the Jenkins console output.'
        }

        aborted {
            echo 'CI/CD pipeline aborted. Check the deployment state before retrying.'
        }

        always {
            echo 'Pipeline execution completed.'
        }
    }
}

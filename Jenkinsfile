pipeline {
    agent any

    options {
        skipDefaultCheckout()
        disableConcurrentBuilds()
        timestamps()
        timeout(time: 30, unit: 'MINUTES')
    }

    environment {
        FRONTEND_IMAGE = 'silunij/clothing-store-frontend'
        BACKEND_IMAGE = 'silunij/clothing-store-backend'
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
                    git --version
                    docker --version
                    docker compose version
                    docker info --format '{{.ServerVersion}}'

                    test -f clothing-store/client/Dockerfile
                    test -f clothing-store/server/Dockerfile
                    test -f clothing-store/docker-compose.yml
                '''
            }
        }

        stage('Build Frontend Image') {
            steps {
                sh '''
                    docker build \
                        -t "$FRONTEND_IMAGE:build-$BUILD_NUMBER" \
                        clothing-store/client
                '''
            }
        }

        stage('Build Backend Image') {
            steps {
                sh '''
                    docker build \
                        -t "$BACKEND_IMAGE:build-$BUILD_NUMBER" \
                        clothing-store/server
                '''
            }
        }

        stage('Verify Images') {
            steps {
                sh '''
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

                        export DOCKER_CONFIG="$(mktemp -d)"

                        trap 'docker logout >/dev/null 2>&1 || true; rm -rf -- "$DOCKER_CONFIG"' EXIT

                        printf '%s' "$DOCKERHUB_TOKEN" | \
                            docker login \
                                --username "$DOCKERHUB_USERNAME" \
                                --password-stdin

                        docker push "$FRONTEND_IMAGE:build-$BUILD_NUMBER"
                        docker push "$BACKEND_IMAGE:build-$BUILD_NUMBER"
                    '''
                }
            }
        }
    }

    post {
        success {
            echo 'Clothing Store pipeline completed successfully.'
        }

        failure {
            echo 'Pipeline failed. Check the Jenkins console output.'
        }

        always {
            echo 'Pipeline execution completed.'
        }
    }
}
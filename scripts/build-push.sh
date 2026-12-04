#!/bin/bash
# Build the application image and push it to AWS ECR or Docker Hub.
# Run from the repository root:  ./scripts/build-push.sh
set -e
set -o pipefail

PROJECT_NAME="Dotnet-Cont-ZeroBlockers"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

# The Dockerfile publishes for linux-x64, so build for amd64 even on ARM hosts
export DOCKER_DEFAULT_PLATFORM=linux/amd64

command -v docker >/dev/null 2>&1 || { echo "ERROR: docker is not installed"; exit 1; }

echo "=== Build and push $IMAGE_NAME ==="
echo "Select the container registry:"
echo "  1) AWS ECR (target platform registry)"
echo "  2) Docker Hub"
read -r -p "Enter choice (1 or 2): " REGISTRY_CHOICE

case "$REGISTRY_CHOICE" in
  1)
    command -v aws >/dev/null 2>&1 || { echo "ERROR: the AWS CLI is not installed"; exit 1; }
    read -r -p "Enter AWS region (for example us-east-1): " AWS_REGION
    read -r -p "Enter AWS account ID: " AWS_ACCOUNT_ID
    if [ -z "$AWS_REGION" ] || [ -z "$AWS_ACCOUNT_ID" ]; then
      echo "ERROR: AWS region and account ID are required"
      exit 1
    fi
    REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
    ECR_REPO="$IMAGE_NAME"
    REPO_PATH="${REGISTRY_URL}/${ECR_REPO}"
    ;;
  2)
    read -r -p "Enter Docker Hub username: " DOCKER_USERNAME
    read -r -s -p "Enter Docker Hub password or access token: " DOCKER_PASSWORD
    echo ""
    if [ -z "$DOCKER_USERNAME" ] || [ -z "$DOCKER_PASSWORD" ]; then
      echo "ERROR: Docker Hub username and password are required"
      exit 1
    fi
    DOCKER_USERNAME=$(echo "$DOCKER_USERNAME" | tr '[:upper:]' '[:lower:]')
    REPO_PATH="${DOCKER_USERNAME}/${IMAGE_NAME}"
    ;;
  *)
    echo "ERROR: invalid choice, enter 1 or 2"
    exit 1
    ;;
esac

read -r -p "Enter IMAGE_TAG (press Enter for latest): " IMAGE_TAG
IMAGE_TAG=$(echo "$IMAGE_TAG" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9._-' '-' | sed 's/^[-.]*//;s/[-.]*$//')
if [ -z "$IMAGE_TAG" ]; then
  IMAGE_TAG="latest"
fi

FULL_IMAGE_NAME="${REPO_PATH}:${IMAGE_TAG}"
echo "Image to build: $FULL_IMAGE_NAME"

echo "=== Step 1/3: Building the Docker image ==="
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Build finished"

echo "=== Step 2/3: Logging in to the registry ==="
if [ "$REGISTRY_CHOICE" = "1" ]; then
  aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY_URL
  echo "Checking the ECR repository $ECR_REPO"
  aws ecr describe-repositories --repository-names $ECR_REPO --region $AWS_REGION >/dev/null 2>&1 || aws ecr create-repository --repository-name $ECR_REPO --region $AWS_REGION
else
  echo "$DOCKER_PASSWORD" | docker login --username "$DOCKER_USERNAME" --password-stdin
fi
echo "Login succeeded"

echo "=== Step 3/3: Pushing the image ==="
docker push "$FULL_IMAGE_NAME"

echo "=== Done ==="
echo "Pushed image: $FULL_IMAGE_NAME"
echo "Use this image URI when running scripts/deploy-image.sh"

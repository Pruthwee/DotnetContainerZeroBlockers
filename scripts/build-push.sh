#!/bin/bash
set -e
set -o pipefail

# Project configuration
PROJECT_NAME="DotnetContainerZeroBlockers"
IMAGE_NAME=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-*//;s/-*$//')

echo "=== Build and Push Docker Image to AWS ECR ==="
echo "Project: $PROJECT_NAME"
echo "Image name: $IMAGE_NAME"

# Prompt for AWS region
read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION

# Prompt for AWS account ID
read -p "Enter AWS account ID: " AWS_ACCOUNT_ID

# Prompt for ECR repository name (defaults to image name)
read -p "Enter ECR repository name (default: $IMAGE_NAME): " ECR_REPO
ECR_REPO="${ECR_REPO:-$IMAGE_NAME}"

# Prompt for image tag first
read -p "Enter image tag (default: latest): " IMAGE_TAG
IMAGE_TAG="${IMAGE_TAG:-latest}"

# Build full image name
REGISTRY_URL="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
FULL_IMAGE_NAME="${REGISTRY_URL}/${ECR_REPO}:${IMAGE_TAG}"

echo ""
echo "=== Configuration ==="
echo "AWS Region: $AWS_REGION"
echo "AWS Account ID: $AWS_ACCOUNT_ID"
echo "ECR Repository: $ECR_REPO"
echo "Image Tag: $IMAGE_TAG"
echo "Full Image Name: $FULL_IMAGE_NAME"
echo ""

# Login to ECR
echo "=== Logging in to AWS ECR ==="
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$REGISTRY_URL"
echo "ECR login successful."
echo ""

# Create ECR repository if it does not exist
echo "=== Checking ECR repository ==="
aws ecr describe-repositories --repository-names "$ECR_REPO" --region "$AWS_REGION" >/dev/null 2>&1 || aws ecr create-repository --repository-name "$ECR_REPO" --region "$AWS_REGION"
echo "ECR repository ready: $ECR_REPO"
echo ""

# Build the Docker image
echo "=== Building Docker image ==="
docker build -f Dockerfile -t "$FULL_IMAGE_NAME" .
echo "Docker build successful."
echo ""

# Push the Docker image
echo "=== Pushing Docker image ==="
docker push "$FULL_IMAGE_NAME"
echo "Docker push successful."
echo ""

echo "=== Done ==="
echo "Image pushed to: $FULL_IMAGE_NAME"

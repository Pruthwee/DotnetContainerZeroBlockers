@echo off
setlocal enabledelayedexpansion

echo === Build and Push Docker Image to AWS ECR ===

set "PROJECT_NAME=DotnetContainerZeroBlockers"

REM Sanitize image name using PowerShell string manipulation
powershell -command "$p = '%PROJECT_NAME%'.ToLower(); ($p -replace '[^a-z0-9]', '-').Trim('-')" > !TEMP!\imagename.txt
set /p IMAGE_NAME=<"!TEMP!\imagename.txt"
del "!TEMP!\imagename.txt"

echo Project: %PROJECT_NAME%
echo Image name: !IMAGE_NAME!

REM Prompt for AWS region
set /p "AWS_REGION=Enter AWS region (e.g. us-east-1): "

REM Prompt for AWS account ID
set /p "AWS_ACCOUNT_ID=Enter AWS account ID: "

REM Prompt for ECR repository name (defaults to image name)
set /p "ECR_REPO=Enter ECR repository name (default: !IMAGE_NAME!): "
if "!ECR_REPO!"=="" set "ECR_REPO=!IMAGE_NAME!"

REM Prompt for image tag
set /p "IMAGE_TAG=Enter image tag (default: latest): "
if "!IMAGE_TAG!"=="" set "IMAGE_TAG=latest"

set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
set "FULL_IMAGE_NAME=!REGISTRY_URL!/!ECR_REPO!:!IMAGE_TAG!"

echo.
echo === Configuration ===
echo AWS Region: !AWS_REGION!
echo AWS Account ID: !AWS_ACCOUNT_ID!
echo ECR Repository: !ECR_REPO!
echo Image Tag: !IMAGE_TAG!
echo Full Image Name: !FULL_IMAGE_NAME!
echo.

REM Login to ECR
echo === Logging in to AWS ECR ===
aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
if !ERRORLEVEL! neq 0 (
    echo ECR login failed
    exit /b 1
)
echo ECR login successful.
echo.

REM Create ECR repository if it does not exist
echo === Checking ECR repository ===
aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
if !ERRORLEVEL! neq 0 (
    echo Creating ECR repository...
    aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to create ECR repository: !ECR_REPO!
        exit /b 1
    )
)
echo ECR repository ready: !ECR_REPO!
echo.

REM Build the Docker image
echo === Building Docker image ===
docker build -f Dockerfile -t "!FULL_IMAGE_NAME!" .
if !ERRORLEVEL! neq 0 (
    echo Docker build failed
    exit /b 1
)
echo Docker build successful.
echo.

REM Push the Docker image
echo === Pushing Docker image ===
docker push "!FULL_IMAGE_NAME!"
if !ERRORLEVEL! neq 0 (
    echo Docker push failed
    exit /b 1
)
echo Docker push successful.
echo.

echo === Done ===
echo Image pushed to: !FULL_IMAGE_NAME!

endlocal

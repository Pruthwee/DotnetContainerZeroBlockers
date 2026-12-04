@echo off & setlocal enabledelayedexpansion
rem Build the application image and push it to AWS ECR or Docker Hub.
rem Run from the repository root  scripts\build-push.bat

set "PROJECT_NAME=Dotnet-Cont-ZeroBlockers"
set "IMAGE_NAME=dotnet-cont-zeroblockers"

rem The Dockerfile publishes for linux-x64, so build for amd64
set "DOCKER_DEFAULT_PLATFORM=linux/amd64"

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR - docker is not installed
  exit /b 1
)

echo === Build and push !IMAGE_NAME! ===
echo Select the container registry
echo   1 - AWS ECR, the target platform registry
echo   2 - Docker Hub
set /p REGISTRY_CHOICE="Enter choice 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" (
  where aws >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo ERROR - the AWS CLI is not installed
    exit /b 1
  )
  set /p AWS_REGION="Enter AWS region, for example us-east-1: "
  set /p AWS_ACCOUNT_ID="Enter AWS account ID: "
  if "!AWS_REGION!"=="" (
    echo ERROR - AWS region is required
    exit /b 1
  )
  if "!AWS_ACCOUNT_ID!"=="" (
    echo ERROR - AWS account ID is required
    exit /b 1
  )
  set "REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com"
  set "ECR_REPO=!IMAGE_NAME!"
  set "REPO_PATH=!REGISTRY_URL!/!ECR_REPO!"
) else if "!REGISTRY_CHOICE!"=="2" (
  set /p DOCKER_USERNAME="Enter Docker Hub username: "
  set /p DOCKER_PASSWORD="Enter Docker Hub password or access token: "
  if "!DOCKER_USERNAME!"=="" (
    echo ERROR - Docker Hub username is required
    exit /b 1
  )
  if "!DOCKER_PASSWORD!"=="" (
    echo ERROR - Docker Hub password is required
    exit /b 1
  )
  set "REPO_PATH=!DOCKER_USERNAME!/!IMAGE_NAME!"
) else (
  echo ERROR - invalid choice, enter 1 or 2
  exit /b 1
)

set /p IMAGE_TAG="Enter IMAGE_TAG, press Enter for latest: "
set "TAG_FILE=%TEMP%\build-push-tag.txt"
powershell -NoProfile -Command "$t = ([string]$env:IMAGE_TAG).ToLower() -replace '[^a-z0-9._-]','-'; $t = $t.Trim('-','.'); if ($t -eq '') { $t = 'latest' }; Set-Content -Path $env:TAG_FILE -Value $t -NoNewline"
if !ERRORLEVEL! neq 0 (
  echo Tag sanitizing failed
  exit /b 1
)
set /p IMAGE_TAG=<"!TAG_FILE!"
del "!TAG_FILE!" >nul 2>&1

set "FULL_IMAGE_NAME=!REPO_PATH!:!IMAGE_TAG!"
echo Image to build !FULL_IMAGE_NAME!

echo === Step 1 of 3 - Building the Docker image ===
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (
  echo Docker build failed
  exit /b 1
)
echo Build finished

echo === Step 2 of 3 - Logging in to the registry ===
if "!REGISTRY_CHOICE!"=="1" (
  aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
  if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
  echo Checking the ECR repository !ECR_REPO!
  aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
  if !ERRORLEVEL! neq 0 (
    echo Creating ECR repository...
    aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!
    if !ERRORLEVEL! neq 0 (echo Creating the ECR repository failed & exit /b 1)
  )
) else (
  echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
  if !ERRORLEVEL! neq 0 (echo Docker login failed & exit /b 1)
)
echo Login succeeded

echo === Step 3 of 3 - Pushing the image ===
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (
  echo Docker push failed
  exit /b 1
)

echo === Done ===
echo Pushed image !FULL_IMAGE_NAME!
echo Use this image URI when running scripts\deploy-image.bat
endlocal

@echo off & setlocal enabledelayedexpansion
rem Build the dotnetcont0block image and push it to AWS ECR or Docker Hub.
rem Run from the repository root with scripts\build-push.bat

set PROJECT_NAME=DotnetCont0Block
set IMAGE_NAME=dotnetcont0block

echo === Build and push for !IMAGE_NAME! ===

where docker >nul 2>&1
if !ERRORLEVEL! neq 0 (echo Docker is required but not installed & exit /b 1)

echo Select the registry
echo   1. AWS ECR
echo   2. Docker Hub
set /p REGISTRY_CHOICE="Enter 1 or 2: "

if "!REGISTRY_CHOICE!"=="1" goto ecr_details
if "!REGISTRY_CHOICE!"=="2" goto hub_details
echo Invalid choice, enter 1 or 2
exit /b 1

:ecr_details
where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (echo The AWS CLI is required for ECR but not installed & exit /b 1)
set /p AWS_REGION="Enter AWS region, for example us-east-1: "
set /p AWS_ACCOUNT_ID="Enter AWS account ID: "
if "!AWS_REGION!"=="" (echo AWS region is required & exit /b 1)
if "!AWS_ACCOUNT_ID!"=="" (echo AWS account ID is required & exit /b 1)
set REGISTRY_URL=!AWS_ACCOUNT_ID!.dkr.ecr.!AWS_REGION!.amazonaws.com
set ECR_REPO=!IMAGE_NAME!
set REPO_PATH=!REGISTRY_URL!/!ECR_REPO!
goto ask_tag

:hub_details
set /p DOCKER_USERNAME="Enter Docker Hub username: "
set /p DOCKER_PASSWORD="Enter Docker Hub password or access token: "
if "!DOCKER_USERNAME!"=="" (echo Docker Hub username is required & exit /b 1)
if "!DOCKER_PASSWORD!"=="" (echo Docker Hub password is required & exit /b 1)
set REPO_PATH=!DOCKER_USERNAME!/!IMAGE_NAME!
goto ask_tag

:ask_tag
set IMAGE_TAG=
set /p IMAGE_TAG="Enter IMAGE_TAG, press Enter for latest: "
set "TAG_FILE=%TEMP%\dotnetcont0block-tag.txt"
powershell -NoProfile -Command "$t = ([string]$env:IMAGE_TAG).ToLower() -replace '[^a-z0-9._-]+','-'; $t = $t.Trim('-','.'); if ([string]::IsNullOrEmpty($t)) { $t = 'latest' }; Write-Output $t" > "!TAG_FILE!"
set /p IMAGE_TAG=<"!TAG_FILE!"
del "!TAG_FILE!" >nul 2>&1
if "!IMAGE_TAG!"=="" set IMAGE_TAG=latest

set FULL_IMAGE_NAME=!REPO_PATH!:!IMAGE_TAG!
echo Image to build is !FULL_IMAGE_NAME!

echo Step 1 of 3, building the Docker image...
docker build -f Dockerfile -t !FULL_IMAGE_NAME! .
if !ERRORLEVEL! neq 0 (echo Docker build failed & exit /b 1)
echo Build complete

echo Step 2 of 3, logging in to the registry...
if "!REGISTRY_CHOICE!"=="1" goto login_ecr

echo !DOCKER_PASSWORD! | docker login --username !DOCKER_USERNAME! --password-stdin
if !ERRORLEVEL! neq 0 (echo Docker Hub login failed & exit /b 1)
goto push_image

:login_ecr
aws ecr get-login-password --region !AWS_REGION! | docker login --username AWS --password-stdin !REGISTRY_URL!
if !ERRORLEVEL! neq 0 (echo ECR login failed & exit /b 1)
aws ecr describe-repositories --repository-names !ECR_REPO! --region !AWS_REGION! >nul 2>&1
if !ERRORLEVEL! neq 0 (echo Creating ECR repository... & aws ecr create-repository --repository-name !ECR_REPO! --region !AWS_REGION!)
if !ERRORLEVEL! neq 0 (echo ECR repository creation failed & exit /b 1)

:push_image
echo Step 3 of 3, pushing !FULL_IMAGE_NAME! ...
docker push !FULL_IMAGE_NAME!
if !ERRORLEVEL! neq 0 (echo Docker push failed & exit /b 1)

echo === Done ===
echo Pushed image !FULL_IMAGE_NAME!
echo Use this image URI when running scripts\deploy-image.bat
endlocal
exit /b 0

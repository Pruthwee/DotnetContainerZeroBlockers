@echo off & setlocal enabledelayedexpansion
rem Deploy the pushed image to AWS EKS.
rem Run from the repository root  scripts\deploy-image.bat

set "APP_NAME=dotnet-cont-zeroblockers"
set "NAMESPACE=dotnet-cont-zeroblockers"
set "SECRET_NAME=dotnet-cont-zeroblockers-secrets"
set "RENDERED=%TEMP%\dotnet-cont-zeroblockers-deployment.yaml"

echo === Deploying !APP_NAME! to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR - the AWS CLI is not installed
  exit /b 1
)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR - kubectl is not installed
  exit /b 1
)
where powershell >nul 2>&1
if !ERRORLEVEL! neq 0 (
  echo ERROR - PowerShell is required
  exit /b 1
)

set /p AWS_REGION="Enter AWS region, for example us-east-1: "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter the full image URI with registry and tag: "

if "!AWS_REGION!"=="" (
  echo ERROR - AWS region is required
  exit /b 1
)
if "!CLUSTER_NAME!"=="" (
  echo ERROR - cluster name is required
  exit /b 1
)
if "!IMAGE_URI!"=="" (
  echo ERROR - image URI is required
  exit /b 1
)

set /p APPSETTINGS__REFRESHTOKENTTL="Enter value for AppSettings__RefreshTokenTTL (or press Enter to skip): "
set /p LOGGING__LOGLEVEL__DEFAULT="Enter value for Logging__LogLevel__Default (or press Enter to skip): "
if "!APPSETTINGS__REFRESHTOKENTTL!"=="" set "APPSETTINGS__REFRESHTOKENTTL=2"
if "!LOGGING__LOGLEVEL__DEFAULT!"=="" set "LOGGING__LOGLEVEL__DEFAULT=Information"

echo The next prompt is the JWT signing secret. cmd cannot hide typed input, so clear the screen afterwards.
set /p APPSETTINGS_SECRET="Enter value for AppSettings__Secret: "
if "!APPSETTINGS_SECRET!"=="" (
  echo ERROR - the JWT signing secret is required
  exit /b 1
)

echo === Configuring kubectl for the EKS cluster ===
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
  echo ERROR - aws eks update-kubeconfig failed. Check the region, the cluster name and your IAM permissions
  exit /b 1
)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
  echo ERROR - kubectl cannot reach the cluster
  exit /b 1
)

echo === Rendering the deployment manifest with the placeholders replaced ===
set "TEMPLATE=kubernetes\deployment.yaml"
powershell -NoProfile -Command "(Get-Content -Raw $env:TEMPLATE).Replace('{{IMAGE_URI}}',$env:IMAGE_URI).Replace('{{NAMESPACE}}',$env:NAMESPACE).Replace('{{APPSETTINGS__REFRESHTOKENTTL}}',$env:APPSETTINGS__REFRESHTOKENTTL).Replace('{{LOGGING__LOGLEVEL__DEFAULT}}',$env:LOGGING__LOGLEVEL__DEFAULT) | Set-Content -NoNewline -Path $env:RENDERED"
if !ERRORLEVEL! neq 0 (
  echo ERROR - could not render the deployment manifest
  exit /b 1
)

echo === Applying the namespace ===
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (
  call :rollback_help
  exit /b 1
)

echo === Creating the Secret !SECRET_NAME! ===
kubectl create secret generic !SECRET_NAME! -n !NAMESPACE! "--from-literal=AppSettings__Secret=!APPSETTINGS_SECRET!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (
  echo Creating the Secret failed
  call :rollback_help
  exit /b 1
)

echo === Applying the deployment, service and ingress ===
kubectl apply -f "!RENDERED!"
if !ERRORLEVEL! neq 0 (
  call :rollback_help
  exit /b 1
)
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 (
  call :rollback_help
  exit /b 1
)
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 (
  call :rollback_help
  exit /b 1
)
del "!RENDERED!" >nul 2>&1

echo === Waiting for the rollout ===
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 (
  call :rollback_help
  exit /b 1
)

echo === Status ===
kubectl get pods,svc,ingress -n !NAMESPACE!

set "HOST_FILE=%TEMP%\dotnet-cont-zeroblockers-ingress-host.txt"
kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!HOST_FILE!" 2>nul
set "INGRESS_HOST="
set /p INGRESS_HOST=<"!HOST_FILE!"
del "!HOST_FILE!" >nul 2>&1
if not "!INGRESS_HOST!"=="" (
  echo Application address is !INGRESS_HOST! and it is served over http
  echo The ingress rule matches the host !APP_NAME!.example.com, so send that Host header or create a DNS record
) else (
  echo The load balancer address is not ready yet. Check again with
  echo   kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE!
)

echo To roll back later
echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo === Deployment finished ===
endlocal
exit /b 0

:rollback_help
echo.
echo Deployment failed. To roll back and inspect
echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo   kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE!
echo   kubectl describe pods -n !NAMESPACE!
echo   kubectl logs deployment/!APP_NAME! -n !NAMESPACE!
exit /b 0

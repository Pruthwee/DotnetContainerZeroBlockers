@echo off & setlocal enabledelayedexpansion
rem Deploy the dotnetcont0block image to AWS EKS with kubectl.
rem Run from the repository root with scripts\deploy-image.bat

set APP_NAME=dotnetcont0block
set NAMESPACE=dotnetcont0block

echo === Deploying !APP_NAME! to AWS EKS ===

where aws >nul 2>&1
if !ERRORLEVEL! neq 0 (echo AWS CLI is required but not installed & exit /b 1)
where kubectl >nul 2>&1
if !ERRORLEVEL! neq 0 (echo kubectl is required but not installed & exit /b 1)

set /p AWS_REGION="Enter AWS region, for example us-east-1: "
set /p CLUSTER_NAME="Enter EKS cluster name: "
set /p IMAGE_URI="Enter the image URI, the full path with registry and tag: "
if "!AWS_REGION!"=="" (echo AWS region is required & exit /b 1)
if "!CLUSTER_NAME!"=="" (echo Cluster name is required & exit /b 1)
if "!IMAGE_URI!"=="" (echo Image URI is required & exit /b 1)

set /p APPSETTINGS_REFRESHTOKENTTL="Enter value for APPSETTINGS_REFRESHTOKENTTL (or press Enter to skip): "
set /p LOGGING_LOGLEVEL_DEFAULT="Enter value for LOGGING_LOGLEVEL_DEFAULT (or press Enter to skip): "
if "!APPSETTINGS_REFRESHTOKENTTL!"=="" set APPSETTINGS_REFRESHTOKENTTL=2
if "!LOGGING_LOGLEVEL_DEFAULT!"=="" set LOGGING_LOGLEVEL_DEFAULT=Information

rem The credential is read without echo through PowerShell
set "SECRET_FILE=%TEMP%\dotnetcont0block-secret.txt"
powershell -NoProfile -Command "$s = Read-Host 'Enter value for AppSettings__Secret, the JWT signing secret' -AsSecureString; [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($s))" > "!SECRET_FILE!"
set /p APPSETTINGS_SECRET=<"!SECRET_FILE!"
del "!SECRET_FILE!" >nul 2>&1
if "!APPSETTINGS_SECRET!"=="" (echo The JWT signing secret is required & exit /b 1)

echo Configuring kubectl for cluster !CLUSTER_NAME! ...
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (echo Could not configure kubectl for the EKS cluster & exit /b 1)
kubectl cluster-info
if !ERRORLEVEL! neq 0 (echo kubectl cannot reach the cluster & exit /b 1)

echo Applying the namespace...
kubectl apply -f kubernetes\namespace.yaml
if !ERRORLEVEL! neq 0 (echo Namespace apply failed & exit /b 1)

echo Creating the Secret !APP_NAME!-secrets ...
kubectl create secret generic !APP_NAME!-secrets -n !NAMESPACE! --from-literal=AppSettings__Secret="!APPSETTINGS_SECRET!" --dry-run=client -o yaml | kubectl apply -f -
if !ERRORLEVEL! neq 0 (echo Secret creation failed & exit /b 1)

echo Replacing the placeholders, the manifest in kubernetes is left unchanged...
set "RENDERED=%TEMP%\dotnetcont0block-deployment.yaml"
powershell -NoProfile -Command "(Get-Content -Raw 'kubernetes\deployment.yaml').Replace('{{IMAGE_URI}}', $env:IMAGE_URI).Replace('{{NAMESPACE}}', $env:NAMESPACE).Replace('{{APPSETTINGS_REFRESHTOKENTTL}}', $env:APPSETTINGS_REFRESHTOKENTTL).Replace('{{LOGGING_LOGLEVEL_DEFAULT}}', $env:LOGGING_LOGLEVEL_DEFAULT) | Set-Content -NoNewline -Path $env:RENDERED"
if !ERRORLEVEL! neq 0 (echo Placeholder replacement failed & exit /b 1)

echo Applying the deployment, service and ingress...
kubectl apply -f "!RENDERED!"
if !ERRORLEVEL! neq 0 (del "!RENDERED!" >nul 2>&1 & goto rollback_help)
del "!RENDERED!" >nul 2>&1
kubectl apply -f kubernetes\service.yaml
if !ERRORLEVEL! neq 0 goto rollback_help
kubectl apply -f kubernetes\ingress.yaml
if !ERRORLEVEL! neq 0 goto rollback_help

echo Waiting for the rollout...
kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE! --timeout=300s
if !ERRORLEVEL! neq 0 goto rollback_help

kubectl get pods,svc,ingress -n !NAMESPACE!

echo Looking up the load balancer address, it can take a few minutes...
set "HOST_FILE=%TEMP%\dotnetcont0block-host.txt"
set INGRESS_HOST=
set TRIES=0

:wait_ingress
set /a TRIES+=1
kubectl get ingress !APP_NAME!-ingress -n !NAMESPACE! -o jsonpath="{.status.loadBalancer.ingress[0].hostname}" > "!HOST_FILE!" 2>nul
set INGRESS_HOST=
set /p INGRESS_HOST=<"!HOST_FILE!"
if not "!INGRESS_HOST!"=="" goto show_url
if !TRIES! geq 10 goto no_url
timeout /t 15 /nobreak >nul
goto wait_ingress

:show_url
del "!HOST_FILE!" >nul 2>&1
echo Application URL is the http address of the host !INGRESS_HOST! on port 80
echo The ingress rule uses the host !APP_NAME!.example.com, send that Host header or point your DNS name at !INGRESS_HOST!
goto done

:no_url
del "!HOST_FILE!" >nul 2>&1
echo The load balancer address is not ready yet, check with kubectl get ingress -n !NAMESPACE!

:done
echo === Deployment finished ===
echo To roll back, run kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
endlocal
exit /b 0

:rollback_help
echo Deployment failed. To roll back, run
echo   kubectl rollout undo deployment/!APP_NAME! -n !NAMESPACE!
echo   kubectl rollout status deployment/!APP_NAME! -n !NAMESPACE!
echo To inspect, run
echo   kubectl describe pods -n !NAMESPACE!
echo   kubectl logs deployment/!APP_NAME! -n !NAMESPACE!
exit /b 1

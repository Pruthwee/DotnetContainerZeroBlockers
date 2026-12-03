@echo off
setlocal enabledelayedexpansion

echo === Deploy Image to AWS EKS ===
echo Namespace: dotnetcontainerzeroblockers
echo Deployment: dotnetcontainerzeroblockers
echo.

REM Prompt for AWS region
set /p "AWS_REGION=Enter AWS region (e.g. us-east-1): "

REM Prompt for EKS cluster name
set /p "CLUSTER_NAME=Enter EKS cluster name: "

REM Prompt for image URI
set /p "IMAGE_URI=Enter full image URI (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com/dotnetcontainerzeroblockers:latest): "

REM Prompt for AppSettings__RefreshTokenTTL (non-credential config)
set /p "REFRESH_TOKEN_TTL=Enter value for AppSettings__RefreshTokenTTL (or press Enter to skip): "
if "!REFRESH_TOKEN_TTL!"=="" set "REFRESH_TOKEN_TTL=2"

REM Prompt for AppSettings__Secret (credential) - hidden input
echo Enter value for AppSettings__Secret (or press Enter to skip):
call :getPassword "SECRET_VALUE"
echo.

echo.
echo === Configuration ===
echo AWS Region: !AWS_REGION!
echo EKS Cluster: !CLUSTER_NAME!
echo Image URI: !IMAGE_URI!
echo AppSettings__RefreshTokenTTL: !REFRESH_TOKEN_TTL!
echo.

REM Configure kubectl for the EKS cluster
echo === Configuring kubectl for EKS ===
aws eks update-kubeconfig --region !AWS_REGION! --name !CLUSTER_NAME!
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to configure kubectl for EKS cluster.
    exit /b 1
)
echo kubectl configured.
echo.

REM Verify cluster connectivity
echo === Verifying cluster connectivity ===
kubectl cluster-info
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to connect to Kubernetes cluster.
    exit /b 1
)
echo Cluster connection verified.
echo.

REM Create Kubernetes Secret for credentials
echo === Creating Kubernetes Secret ===
if not "!SECRET_VALUE!"=="" (
    kubectl create secret generic dotnetcontainerzeroblockers-secrets -n dotnetcontainerzeroblockers ^
        --from-literal="AppSettings__Secret=!SECRET_VALUE!" ^
        --dry-run=client -o yaml | kubectl apply -f -
    if !ERRORLEVEL! neq 0 (
        echo ERROR: Failed to create Kubernetes Secret.
        exit /b 1
    )
    echo Secret created: dotnetcontainerzeroblockers-secrets
) else (
    echo No secret value provided, skipping secret creation.
)
echo.

REM Apply namespace
echo === Applying namespace ===
kubectl apply -f kubernetes/namespace.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply namespace.
    exit /b 1
)
echo Namespace applied.
echo.

REM Replace placeholders in deployment.yaml and apply
echo === Applying deployment ===
sed -i.bak "s|{{NAMESPACE}}|dotnetcontainerzeroblockers|g" kubernetes/deployment.yaml
sed -i.bak "s|{{IMAGE_URI}}|!IMAGE_URI!|g" kubernetes/deployment.yaml
sed -i.bak "s|{{AppSettings__RefreshTokenTTL}}|!REFRESH_TOKEN_TTL!|g" kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

kubectl apply -f kubernetes/deployment.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply deployment.
    exit /b 1
)
echo Deployment applied.
echo.

REM Apply service
echo === Applying service ===
sed -i.bak "s|{{NAMESPACE}}|dotnetcontainerzeroblockers|g" kubernetes/service.yaml
rm -f kubernetes/service.yaml.bak
kubectl apply -f kubernetes/service.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply service.
    exit /b 1
)
echo Service applied.
echo.

REM Apply ingress
echo === Applying ingress ===
sed -i.bak "s|{{NAMESPACE}}|dotnetcontainerzeroblockers|g" kubernetes/ingress.yaml
rm -f kubernetes/ingress.yaml.bak
kubectl apply -f kubernetes/ingress.yaml
if !ERRORLEVEL! neq 0 (
    echo ERROR: Failed to apply ingress.
    exit /b 1
)
echo Ingress applied.
echo.

REM Wait for deployment rollout
echo === Waiting for deployment rollout ===
kubectl rollout status deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
if !ERRORLEVEL! neq 0 (
    echo ERROR: Deployment rollout failed.
    echo Rollback with: kubectl rollout undo deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
    exit /b 1
)
echo Deployment rollout complete.
echo.

REM Show resources
echo === Deployed Resources ===
kubectl get pods,svc,ingress -n dotnetcontainerzeroblockers
echo.

REM Show application URL
echo === Application URL ===
echo Application is available at: http://dotnetcontainerzeroblockers.example.com
echo.

echo === Deployment Complete ===
echo If the deployment fails, rollback with:
echo   kubectl rollout undo deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers

endlocal
exit /b 0

:getPassword
set "%~1="
set "psCommand=powershell -Command "$pword = read-host 'Enter password' -AsSecureString ; ^
    $BSTR = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($pword); ^
    [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)""
!psCommand! > "!TEMP!\password.txt"
set /p "%~1="<"!TEMP!\password.txt"
del "!TEMP!\password.txt"
goto :eof

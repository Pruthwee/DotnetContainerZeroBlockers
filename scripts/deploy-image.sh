#!/bin/bash
set -e
set -o pipefail

NAMESPACE="dotnetcontainerzeroblockers"
DEPLOY_NAME="dotnetcontainerzeroblockers"

echo "=== Deploy Image to AWS EKS ==="
echo "Namespace: $NAMESPACE"
echo "Deployment: $DEPLOY_NAME"
echo ""

# Prompt for AWS region
read -p "Enter AWS region (e.g. us-east-1): " AWS_REGION

# Prompt for EKS cluster name
read -p "Enter EKS cluster name: " CLUSTER_NAME

# Prompt for image URI
read -p "Enter full image URI (e.g. 123456789012.dkr.ecr.us-east-1.amazonaws.com/dotnetcontainerzeroblockers:latest): " IMAGE_URI

# Prompt for AppSettings__RefreshTokenTTL (non-credential config)
read -p "Enter value for AppSettings__RefreshTokenTTL (or press Enter to skip): " REFRESH_TOKEN_TTL
REFRESH_TOKEN_TTL="${REFRESH_TOKEN_TTL:-2}"

# Prompt for AppSettings__Secret (credential) - do not echo
read -s -p "Enter value for AppSettings__Secret (or press Enter to skip): " SECRET_VALUE
echo ""

echo ""
echo "=== Configuration ==="
echo "AWS Region: $AWS_REGION"
echo "EKS Cluster: $CLUSTER_NAME"
echo "Image URI: $IMAGE_URI"
echo "AppSettings__RefreshTokenTTL: $REFRESH_TOKEN_TTL"
echo ""

# Configure kubectl for the EKS cluster
echo "=== Configuring kubectl for EKS ==="
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to configure kubectl for EKS cluster."
    exit 1
fi
echo "kubectl configured."
echo ""

# Verify cluster connectivity
echo "=== Verifying cluster connectivity ==="
kubectl cluster-info || { echo "ERROR: Failed to connect to Kubernetes cluster."; exit 1; }
echo "Cluster connection verified."
echo ""

# Create Kubernetes Secret for credentials
echo "=== Creating Kubernetes Secret ==="
if [ -n "$SECRET_VALUE" ]; then
    kubectl create secret generic "${DEPLOY_NAME}-secrets" -n "$NAMESPACE" \
        --from-literal="AppSettings__Secret=${SECRET_VALUE}" \
        --dry-run=client -o yaml | kubectl apply -f -
    if [ $? -ne 0 ]; then
        echo "ERROR: Failed to create Kubernetes Secret."
        exit 1
    fi
    echo "Secret created: ${DEPLOY_NAME}-secrets"
else
    echo "No secret value provided, skipping secret creation."
fi
echo ""

# Apply namespace
echo "=== Applying namespace ==="
kubectl apply -f kubernetes/namespace.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply namespace."
    exit 1
fi
echo "Namespace applied."
echo ""

# Replace placeholders in deployment.yaml and apply
echo "=== Applying deployment ==="
# Replace {{NAMESPACE}} placeholder
sed -i.bak "s|{{NAMESPACE}}|${NAMESPACE}|g" kubernetes/deployment.yaml
# Replace {{IMAGE_URI}} placeholder
sed -i.bak "s|{{IMAGE_URI}}|${IMAGE_URI}|g" kubernetes/deployment.yaml
# Replace {{AppSettings__RefreshTokenTTL}} placeholder
sed -i.bak "s|{{AppSettings__RefreshTokenTTL}}|${REFRESH_TOKEN_TTL}|g" kubernetes/deployment.yaml
# Remove .bak files
rm -f kubernetes/deployment.yaml.bak

kubectl apply -f kubernetes/deployment.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply deployment."
    exit 1
fi
echo "Deployment applied."
echo ""

# Apply service
echo "=== Applying service ==="
sed -i.bak "s|{{NAMESPACE}}|${NAMESPACE}|g" kubernetes/service.yaml
rm -f kubernetes/service.yaml.bak
kubectl apply -f kubernetes/service.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply service."
    exit 1
fi
echo "Service applied."
echo ""

# Apply ingress
echo "=== Applying ingress ==="
sed -i.bak "s|{{NAMESPACE}}|${NAMESPACE}|g" kubernetes/ingress.yaml
rm -f kubernetes/ingress.yaml.bak
kubectl apply -f kubernetes/ingress.yaml
if [ $? -ne 0 ]; then
    echo "ERROR: Failed to apply ingress."
    exit 1
fi
echo "Ingress applied."
echo ""

# Wait for deployment rollout
echo "=== Waiting for deployment rollout ==="
kubectl rollout status deployment/${DEPLOY_NAME} -n "$NAMESPACE"
if [ $? -ne 0 ]; then
    echo "ERROR: Deployment rollout failed."
    echo "Rollback with: kubectl rollout undo deployment/${DEPLOY_NAME} -n $NAMESPACE"
    exit 1
fi
echo "Deployment rollout complete."
echo ""

# Show resources
echo "=== Deployed Resources ==="
kubectl get pods,svc,ingress -n "$NAMESPACE"
echo ""

# Show application URL
echo "=== Application URL ==="
echo "Application is available at: http://${DEPLOY_NAME}.example.com"
echo ""

echo "=== Deployment Complete ==="
echo "If the deployment fails, rollback with:"
echo "  kubectl rollout undo deployment/${DEPLOY_NAME} -n $NAMESPACE"

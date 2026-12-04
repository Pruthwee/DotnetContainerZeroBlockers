#!/bin/bash
# Deploy the pushed image to AWS EKS.
# Run from the repository root:  ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="dotnet-cont-zeroblockers"
NAMESPACE="dotnet-cont-zeroblockers"
SECRET_NAME="${APP_NAME}-secrets"

echo "=== Deploying $APP_NAME to AWS EKS ==="

command -v aws >/dev/null 2>&1 || { echo "ERROR: the AWS CLI is not installed"; exit 1; }
command -v kubectl >/dev/null 2>&1 || { echo "ERROR: kubectl is not installed"; exit 1; }

# The manifest is edited in place by sed; restore the template when the script ends
cp kubernetes/deployment.yaml "${TMPDIR:-/tmp}/${APP_NAME}-deployment.template.yaml"
restore_template() {
  cp "${TMPDIR:-/tmp}/${APP_NAME}-deployment.template.yaml" kubernetes/deployment.yaml
  rm -f "${TMPDIR:-/tmp}/${APP_NAME}-deployment.template.yaml"
}
trap restore_template EXIT

read -r -p "Enter AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the full image URI with registry and tag (for example 123456789012.dkr.ecr.us-east-1.amazonaws.com/$APP_NAME:latest): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "ERROR: AWS region, cluster name and image URI are required"
  exit 1
fi

# Environment variables of the application's configuration
read -r -p "Enter value for AppSettings__RefreshTokenTTL (or press Enter to skip): " APPSETTINGS__REFRESHTOKENTTL
read -r -p "Enter value for Logging__LogLevel__Default (or press Enter to skip): " LOGGING__LOGLEVEL__DEFAULT
# A skipped variable gets the application's default
APPSETTINGS__REFRESHTOKENTTL="${APPSETTINGS__REFRESHTOKENTTL:-2}"
LOGGING__LOGLEVEL__DEFAULT="${LOGGING__LOGLEVEL__DEFAULT:-Information}"

# Credential: the JWT signing secret, not echoed
read -r -s -p "Enter value for AppSettings__Secret (JWT signing secret, input is hidden): " APPSETTINGS_SECRET
echo ""
if [ -z "$APPSETTINGS_SECRET" ]; then
  echo "ERROR: the JWT signing secret is required"
  exit 1
fi

echo "=== Configuring kubectl for the EKS cluster ==="
aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME || { echo "ERROR: aws eks update-kubeconfig failed. Check the region, the cluster name and your IAM permissions"; exit 1; }
kubectl cluster-info || exit 1

echo "=== Replacing placeholders in kubernetes/deployment.yaml ==="
sed -i.bak 's|{{IMAGE_URI}}|'$IMAGE_URI'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'$NAMESPACE'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APPSETTINGS__REFRESHTOKENTTL}}|'$APPSETTINGS__REFRESHTOKENTTL'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{LOGGING__LOGLEVEL__DEFAULT}}|'$LOGGING__LOGLEVEL__DEFAULT'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

rollback_help() {
  echo ""
  echo "Deployment failed. To roll back and inspect"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl rollout status deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
}

echo "=== Applying the namespace ==="
kubectl apply -f kubernetes/namespace.yaml || { rollback_help; exit 1; }

echo "=== Creating the Secret $SECRET_NAME ==="
kubectl create secret generic "$SECRET_NAME" -n "$NAMESPACE" --from-literal=AppSettings__Secret="$APPSETTINGS_SECRET" --dry-run=client -o yaml | kubectl apply -f - || { rollback_help; exit 1; }

echo "=== Applying the deployment, service and ingress ==="
kubectl apply -f kubernetes/deployment.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/service.yaml || { rollback_help; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { rollback_help; exit 1; }

echo "=== Waiting for the rollout ==="
kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=300s || { rollback_help; exit 1; }

echo "=== Status ==="
kubectl get pods,svc,ingress -n $NAMESPACE

INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
if [ -n "$INGRESS_HOST" ]; then
  echo "Application URL: http://$INGRESS_HOST (the ingress rule matches the host $APP_NAME.example.com, so send that Host header or create a DNS record)"
else
  echo "The load balancer address is not ready yet. Check again with"
  echo "  kubectl get ingress ${APP_NAME}-ingress -n $NAMESPACE"
fi

echo "To roll back later"
echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
echo "=== Deployment finished ==="

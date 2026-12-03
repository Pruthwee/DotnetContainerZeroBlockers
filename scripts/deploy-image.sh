#!/bin/bash
# Deploy the dotnetcont0block image to AWS EKS with kubectl.
# Run from the repository root: ./scripts/deploy-image.sh
set -e
set -o pipefail

APP_NAME="dotnetcont0block"
NAMESPACE="$APP_NAME"
DEPLOYMENT_FILE="kubernetes/deployment.yaml"

echo "=== Deploying $APP_NAME to AWS EKS ==="

# ---- prerequisites ----
for tool in aws kubectl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "ERROR: $tool is required but not installed."
    exit 1
  fi
done

# ---- cluster details ----
read -r -p "Enter AWS region (for example us-east-1): " AWS_REGION
read -r -p "Enter EKS cluster name: " CLUSTER_NAME
read -r -p "Enter the image URI (registry/repository:tag): " IMAGE_URI

if [ -z "$AWS_REGION" ] || [ -z "$CLUSTER_NAME" ] || [ -z "$IMAGE_URI" ]; then
  echo "ERROR: region, cluster name and image URI are required."
  exit 1
fi

# ---- application environment variables ----
read -r -p "Enter value for APPSETTINGS_REFRESHTOKENTTL (or press Enter to skip): " APPSETTINGS_REFRESHTOKENTTL
read -r -p "Enter value for LOGGING_LOGLEVEL_DEFAULT (or press Enter to skip): " LOGGING_LOGLEVEL_DEFAULT
APPSETTINGS_REFRESHTOKENTTL="${APPSETTINGS_REFRESHTOKENTTL:-2}"
LOGGING_LOGLEVEL_DEFAULT="${LOGGING_LOGLEVEL_DEFAULT:-Information}"

# ---- credential, read without echo ----
read -r -s -p "Enter value for AppSettings__Secret (JWT signing secret): " APPSETTINGS_SECRET
echo
if [ -z "$APPSETTINGS_SECRET" ]; then
  echo "ERROR: the JWT signing secret is required."
  exit 1
fi

# keep the template manifest as it was, restore it when the script ends
TEMPLATE_COPY=$(mktemp)
cp "$DEPLOYMENT_FILE" "$TEMPLATE_COPY"
restore_template() {
  cp "$TEMPLATE_COPY" "$DEPLOYMENT_FILE"
  rm -f "$TEMPLATE_COPY"
}
trap restore_template EXIT

print_rollback() {
  echo "Deployment failed. To roll back, run"
  echo "  kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"
  echo "  kubectl rollout status deployment/$APP_NAME -n $NAMESPACE"
  echo "To inspect, run"
  echo "  kubectl describe pods -n $NAMESPACE"
  echo "  kubectl logs deployment/$APP_NAME -n $NAMESPACE"
}

# ---- configure kubectl ----
echo "Configuring kubectl for cluster $CLUSTER_NAME ..."
if ! aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"; then
  echo "ERROR: could not configure kubectl for the EKS cluster."
  exit 1
fi
kubectl cluster-info || exit 1

# ---- namespace ----
echo "Applying the namespace..."
kubectl apply -f kubernetes/namespace.yaml || { echo "ERROR: namespace apply failed."; exit 1; }

# ---- secret ----
echo "Creating the Secret $APP_NAME-secrets ..."
kubectl create secret generic "$APP_NAME-secrets" -n "$NAMESPACE" \
  --from-literal=AppSettings__Secret="$APPSETTINGS_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f - || { echo "ERROR: secret creation failed."; exit 1; }

# ---- fill in the placeholders ----
echo "Replacing the placeholders in $DEPLOYMENT_FILE ..."
sed -i.bak 's|{{IMAGE_URI}}|'$IMAGE_URI'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{NAMESPACE}}|'$NAMESPACE'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{APPSETTINGS_REFRESHTOKENTTL}}|'$APPSETTINGS_REFRESHTOKENTTL'|g' kubernetes/deployment.yaml
sed -i.bak 's|{{LOGGING_LOGLEVEL_DEFAULT}}|'$LOGGING_LOGLEVEL_DEFAULT'|g' kubernetes/deployment.yaml
rm -f kubernetes/deployment.yaml.bak

# ---- apply the manifests ----
echo "Applying the deployment, service and ingress..."
kubectl apply -f kubernetes/deployment.yaml || { print_rollback; exit 1; }
kubectl apply -f kubernetes/service.yaml || { print_rollback; exit 1; }
kubectl apply -f kubernetes/ingress.yaml || { print_rollback; exit 1; }

# ---- wait for the rollout ----
echo "Waiting for the rollout..."
if ! kubectl rollout status deployment/$APP_NAME -n $NAMESPACE --timeout=300s; then
  print_rollback
  exit 1
fi

# ---- status ----
kubectl get pods,svc,ingress -n "$NAMESPACE"

echo "Looking up the load balancer address (it can take a few minutes)..."
INGRESS_HOST=""
for i in 1 2 3 4 5 6 7 8 9 10; do
  INGRESS_HOST=$(kubectl get ingress ${APP_NAME}-ingress -n "$NAMESPACE" -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  if [ -n "$INGRESS_HOST" ]; then
    break
  fi
  sleep 15
done

if [ -n "$INGRESS_HOST" ]; then
  echo "Application URL: http://$INGRESS_HOST"
  echo "The ingress rule uses the host $APP_NAME.example.com, send that Host header or point your DNS name at $INGRESS_HOST."
else
  echo "The load balancer address is not ready yet. Check with"
  echo "  kubectl get ingress -n $NAMESPACE"
fi

echo "=== Deployment finished ==="
echo "To roll back, run kubectl rollout undo deployment/$APP_NAME -n $NAMESPACE"

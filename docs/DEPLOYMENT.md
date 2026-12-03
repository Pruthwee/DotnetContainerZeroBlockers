# Deployment Guide — DotnetContainerZeroBlockers

## Overview

This document describes how to build, push, and deploy the **DotnetContainerZeroBlockers** .NET 6.0 Web API to AWS Elastic Kubernetes Service (EKS).

The application is a JWT Authentication API with Refresh Tokens, built on .NET 6.0 and using an in-memory database for simplicity. It exposes a REST API on port **8080**.

## Prerequisites and System Requirements

### Local Development

- **Docker** 20.10+ (for building and running the container locally)
- **Docker Compose** 1.29+ (for local multi-container orchestration)
- **.NET 6.0 SDK** (only if building outside Docker)
- **Windows**: Docker Desktop for Windows

### AWS EKS Deployment

- **AWS CLI** 2.x
- **kubectl** 1.21+ (matching your EKS cluster version)
- **eksctl** (optional, for cluster creation)
- **AWS IAM permissions** for:
  - ECR: `ecr:GetAuthorizationToken`, `ecr:BatchCheckLayerAvailability`, `ecr:CompleteLayerUpload`, `ecr:UploadLayerPart`, `ecr:InitiateLayerUpload`, `ecr:PutImage`, `ecr:BatchGetImage`, `ecr:DescribeRepositories`, `ecr:CreateRepository`
  - EKS: `eks:DescribeCluster`, `eks:UpdateKubeconfig` (via AWS CLI)
  - STS: `sts:GetCallerIdentity`
- **Docker** (for building and pushing images)

### Container Base Image

- **Build stage**: `mcr.microsoft.com/dotnet/sdk:6.0`
- **Runtime stage**: `mcr.microsoft.com/dotnet/runtime:6.0` (as specified by the job configuration)

The application is published as a **self-contained** deployment targeting .NET 6.0 with runtime identifier `linux-x64`. The `runtime:6.0` base image does not include the ASP.NET Core shared framework, so the publish step uses `--self-contained true` to bundle all required runtime dependencies into the image.

## Local Setup with Docker Compose

1. Set the required environment variables:

   ```bash
   export AppSettings__Secret="your-jwt-secret-key"
   export AppSettings__RefreshTokenTTL="2"
   ```

2. Build and start the application:

   ```bash
   docker-compose up --build
   ```

3. The API will be available at `http://localhost:8080`.

### Docker Compose Configuration

The `docker-compose.yml` file defines a single service (`dotnetcontainerzeroblockers`) with:

- **Image**: `dotnetcontainerzeroblockers:latest`
- **Port mapping**: `8080:8080`
- **Environment variables**:
  - `ASPNETCORE_URLS=http://+:8080` — configures Kestrel to listen on port 8080
  - `AppSettings__Secret` — JWT signing secret (required, must be set)
  - `AppSettings__RefreshTokenTTL` — refresh token time-to-live in days (default: 2)
- **Volumes**: mounts `appsettings.json` as read-only for configuration

### Environment Variables

| Variable | Description | Required | Default |
|---|---|---|---|
| `AppSettings__Secret` | Secret key used to sign and verify JWT tokens | Yes | — |
| `AppSettings__RefreshTokenTTL` | Refresh token time-to-live in days | No | 2 |
| `ASPNETCORE_URLS` | Kestrel URL binding | No | `http://+:8080` |

## Building and Pushing

### Linux / macOS

```bash
./scripts/build-push.sh
```

### Windows

```cmd
scripts\build-push.bat
```

The build-push scripts will:

1. Prompt for the AWS region.
2. Prompt for the AWS account ID.
3. Prompt for the ECR repository name (defaults to `dotnetcontainerzeroblockers`).
4. Prompt for the image tag (defaults to `latest`).
5. Log in to AWS ECR using `aws ecr get-login-password`.
6. Create the ECR repository if it does not exist.
7. Build the Docker image with `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`.
8. Push the image to ECR.

The image name is derived from the project name: `DotnetContainerZeroBlockers` → `dotnetcontainerzeroblockers` (lowercased, non-alphanumeric characters replaced with hyphens, no leading/trailing hyphens).

## AWS EKS Deployment

### EKS Cluster Setup

If you do not already have an EKS cluster:

```bash
eksctl create cluster \
  --name <cluster-name> \
  --region <aws-region> \
  --nodegroup-name standard-workers \
  --node-type t3.medium \
  --nodes 2 \
  --nodes-max 4
```

### kubectl Configuration

Configure kubectl to communicate with your EKS cluster:

```bash
aws eks update-kubeconfig --region <aws-region> --name <cluster-name>
```

Verify connectivity:

```bash
kubectl cluster-info
```

### Deploying the Application

```bash
./scripts/deploy-image.sh
```

Or on Windows:

```cmd
scripts\deploy-image.bat
```

The deploy-image scripts will:

1. Prompt for the AWS region and EKS cluster name.
2. Configure kubectl using `aws eks update-kubeconfig`.
3. Verify cluster connectivity with `kubectl cluster-info`.
4. Prompt for the full image URI (e.g., `123456789012.dkr.ecr.us-east-1.amazonaws.com/dotnetcontainerzeroblockers:latest`).
5. Prompt for `AppSettings__RefreshTokenTTL` (non-credential configuration value).
6. Prompt for `AppSettings__Secret` (credential, entered hidden).
7. Create a Kubernetes Secret (`dotnetcontainerzeroblockers-secrets`) containing the JWT signing secret.
8. Replace placeholders (`{{IMAGE_URI}}`, `{{NAMESPACE}}`, `{{AppSettings__RefreshTokenTTL}}`) in the Kubernetes manifests using `sed`.
9. Apply the manifests in order: `namespace.yaml` → `deployment.yaml` → `service.yaml` → `ingress.yaml`.
10. Wait for the deployment rollout to complete with `kubectl rollout status`.
11. Display the deployed pods, services, and ingress resources.

### Kubernetes Manifests

All manifests are in the `kubernetes/` directory:

| File | Description |
|---|---|
| `namespace.yaml` | Creates the `dotnetcontainerzeroblockers` namespace |
| `deployment.yaml` | Defines the Deployment with 2 replicas, resource limits, and probes |
| `service.yaml` | Creates a ClusterIP Service exposing port 80 → container port 8080 |
| `ingress.yaml` | Configures an AWS ALB Ingress for external access |

#### Deployment Details

- **Replicas**: 2 (for high availability)
- **Container port**: 8080
- **Resources**:
  - Requests: CPU 250m, Memory 512Mi
  - Limits: CPU 500m, Memory 1Gi
- **Probes**: The application does **not** have a health endpoint. A `tcpSocket` probe on port 8080 is used for both liveness and readiness checks.
- **Secret**: The `AppSettings__Secret` credential is read from the Kubernetes Secret `dotnetcontainerzeroblockers-secrets` via `secretKeyRef`.

#### Ingress Details

The ingress uses the AWS Load Balancer Controller with the following annotations:

- `kubernetes.io/ingress.class: alb`
- `alb.ingress.kubernetes.io/scheme: internet-facing`

The ingress exposes the application at `http://dotnetcontainerzeroblockers.example.com`.

### Rollback

If the deployment fails, roll back with:

```bash
kubectl rollout undo deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
```

## Configuration Management

Configuration is managed through environment variables. The application reads configuration from `appsettings.json` and environment variables (via .NET's standard configuration system).

In Kubernetes, environment variables are set in the Deployment manifest. Non-credential values are set directly as environment variables (with `{{...}}` placeholders replaced at deploy time). Credentials are stored in a Kubernetes Secret and referenced via `valueFrom.secretKeyRef`.

### Managing Secrets

To update the JWT secret:

```bash
kubectl create secret generic dotnetcontainerzeroblockers-secrets \
  -n dotnetcontainerzeroblockers \
  --from-literal="AppSettings__Secret=your-new-secret" \
  --dry-run=client -o yaml | kubectl apply -f -
```

Then restart the deployment:

```bash
kubectl rollout restart deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
```

## Security Considerations and Best Practices

1. **JWT Secret**: The `AppSettings__Secret` is a critical credential. Never hardcode it in source control or container images. It is stored in a Kubernetes Secret and injected at runtime.

2. **Non-root User**: The Docker image runs as a non-root user (`app`) for security.

3. **Read-only Filesystem**: The application does not write to the filesystem at runtime. Consider adding a read-only root filesystem in the Deployment for additional hardening.

4. **Image Scanning**: Scan container images for vulnerabilities before pushing to ECR. AWS ECR provides built-in image scanning.

5. **Network Policies**: Consider applying Kubernetes Network Policies to restrict traffic between pods.

6. **Least Privilege IAM**: Ensure the IAM role used for ECR and EKS operations follows the principle of least privilege.

7. **TLS**: The ingress is configured as internet-facing. For production, add TLS termination using cert-manager or AWS Certificate Manager.

8. **Resource Limits**: The Deployment sets CPU and memory limits to prevent resource exhaustion.

## .NET Notes

- **Framework**: .NET 6.0 (`net6.0`)
- **SDK Image**: `mcr.microsoft.com/dotnet/sdk:6.0`
- **Runtime Image**: `mcr.microsoft.com/dotnet/runtime:6.0`
- **Build Tool**: MSBuild (via `dotnet publish`)
- **Project Type**: ASP.NET Core Web API
- **Entry Point**: `dotnet WebApi.dll`
- **Port**: 8080 (configured via `ASPNETCORE_URLS=http://+:8080`)
- **Database**: The application uses `Microsoft.EntityFrameworkCore.InMemory` as an in-memory database. No external database is required or configured.
- **Self-Contained Publish**: The `runtime:6.0` base image does not include the ASP.NET Core shared framework. The Dockerfile publishes the application as **self-contained** (`dotnet publish -c Release -o /app/publish -r linux-x64 --self-contained true`) to include all required runtime dependencies in the image.
- **Health Endpoint**: The application does **not** have a health endpoint. The Kubernetes liveness and readiness probes use `tcpSocket` on port 8080 instead of an HTTP health check.

## Troubleshooting

### Pod Failures

Check pod status and logs:

```bash
kubectl get pods -n dotnetcontainerzeroblockers
kubectl describe pod <pod-name> -n dotnetcontainerzeroblockers
kubectl logs <pod-name> -n dotnetcontainerzeroblockers
```

Common causes:
- Missing or invalid `AppSettings__Secret` in the Secret
- Image pull failures (check ECR repository and IAM permissions)
- Resource constraints (check CPU/memory limits)

### Service Issues

Check the service and endpoints:

```bash
kubectl get svc -n dotnetcontainerzeroblockers
kubectl describe svc dotnetcontainerzeroblockers-service -n dotnetcontainerzeroblockers
kubectl get endpoints -n dotnetcontainerzeroblockers
```

### Ingress Problems

Check the ingress status and events:

```bash
kubectl get ingress -n dotnetcontainerzeroblockers
kubectl describe ingress dotnetcontainerzeroblockers-ingress -n dotnetcontainerzeroblockers
```

Ensure the AWS Load Balancer Controller is installed in the cluster:

```bash
kubectl get deployment -n kube-system | grep aws-load-balancer-controller
```

### ECR Issues

If image pulls fail:

```bash
aws ecr get-login-password --region <aws-region> | docker login --username AWS --password-stdin <account-id>.dkr.ecr.<region>.amazonaws.com
docker pull <account-id>.dkr.ecr.<region>.amazonaws.com/dotnetcontainerzeroblockers:latest
```

## Scaling and Management

### Horizontal Pod Autoscaler (HPA)

To enable auto-scaling based on CPU utilization:

```yaml
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: dotnetcontainerzeroblockers-hpa
  namespace: dotnetcontainerzeroblockers
spec:
  scaleTargetRef:
    apiVersion: apps/v1
    kind: Deployment
    name: dotnetcontainerzeroblockers
  minReplicas: 2
  maxReplicas: 10
  metrics:
    - type: Resource
      resource:
        name: cpu
        target:
          type: Utilization
          averageUtilization: 70
```

Apply with:

```bash
kubectl apply -f kubernetes/hpa.yaml
```

### Rolling Updates

The Deployment uses a rolling update strategy by default. To update the image:

```bash
kubectl set image deployment/dotnetcontainerzeroblockers \
  dotnetcontainerzeroblockers=<new-image-uri> \
  -n dotnetcontainerzeroblockers
```

Monitor the rollout:

```bash
kubectl rollout status deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
```

### Rollbacks

```bash
kubectl rollout undo deployment/dotnetcontainerzeroblockers -n dotnetcontainerzeroblockers
```

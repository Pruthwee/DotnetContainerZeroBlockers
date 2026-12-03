# DotnetCont0Block Deployment Guide (AWS EKS)

This guide covers containerizing and deploying the DotnetCont0Block ASP.NET Core Web API (`WebApi.csproj`, `net6.0`) to AWS EKS.

## 1. Prerequisites and system requirements

- Docker 20.10 or later (Docker Desktop or Docker Engine), with at least 2 GB free memory for the build.
- AWS CLI v2, configured with `aws configure` or SSO.
- `kubectl` within one minor version of your cluster.
- `eksctl` (to create and manage the cluster).
- Bash on Linux or macOS, or Windows cmd or PowerShell for the `.bat` scripts. The `.bat` scripts use PowerShell for string handling.
- IAM permissions for the deploying user or role:
  - ECR: `ecr:GetAuthorizationToken`, `ecr:DescribeRepositories`, `ecr:CreateRepository`, `ecr:BatchCheckLayerAvailability`, `ecr:InitiateLayerUpload`, `ecr:UploadLayerPart`, `ecr:CompleteLayerUpload`, `ecr:PutImage`.
  - EKS: `eks:DescribeCluster`, `eks:ListClusters` (and the cluster's `aws-auth` or access entry mapping the identity to a Kubernetes role that can create namespaces, secrets, deployments, services and ingresses).
  - For creating clusters with eksctl: CloudFormation, EC2, IAM and EKS permissions.
- The AWS Load Balancer Controller installed in the cluster (needed by the Ingress).

## 2. The application

| Item | Value |
| --- | --- |
| Project | `WebApi.csproj`, SDK `Microsoft.NET.Sdk.Web`, `net6.0` |
| Entry point | `Program.cs` (minimal hosting, `WebApplication.CreateBuilder`) |
| Data | EF Core InMemory (`DataContext`), re-created at every start, nothing is persisted |
| Port | 8080 in the container (`ASPNETCORE_URLS=http://+:8080`) |
| Health endpoint | None. The application has no health endpoint and none was added. The Kubernetes probes use a TCP check on port 8080 |
| Secret | `AppSettings:Secret` (JWT signing key), environment variable `AppSettings__Secret` |

## 3. Local setup with Docker Compose

`docker-compose.yml` has a single service, `dotnetcont0block`. The JWT secret is never written in the file. Set it in your shell:

```bash
export AppSettings__Secret='a-long-random-string'
docker compose up --build
```

On Windows PowerShell: `$env:AppSettings__Secret = 'a-long-random-string'`.

The API is then on `http://localhost:8080`. Optional variables: `ASPNETCORE_ENVIRONMENT` (default `Production`), `APPSETTINGS_REFRESHTOKENTTL` (default 2), `LOGGING_LOGLEVEL_DEFAULT` (default `Information`). Volumes: `./appsettings.json` is mounted read-only at `/app/appsettings.json` and the named volume `dotnetcont0block-data` at `/app/data`.

## 4. Build and push the image

Run the scripts from the repository root.

```bash
./scripts/build-push.sh        # Linux and macOS
scripts\build-push.bat         # Windows
```

The script asks for the registry (1 for AWS ECR, 2 for Docker Hub), then the details of the chosen one (region and account ID for ECR, user name and password for Docker Hub), then `IMAGE_TAG` (empty means `latest`). It builds `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, logs in (ECR: `aws ecr get-login-password ... | docker login --username AWS --password-stdin`), creates the ECR repository `dotnetcont0block` when missing, and pushes. Note the printed image URI for the deployment.

## 5. The Dockerfile and .NET notes

- Build stage: `mcr.microsoft.com/dotnet/sdk:6.0`. `WebApi.csproj` is copied first and restored, then the source is copied and one `dotnet publish -c Release -r linux-x64 --self-contained true -o /app/publish` runs.
- Runtime stage: `mcr.microsoft.com/dotnet/runtime:6.0`. This image has the .NET runtime but **not** the ASP.NET Core shared framework that this web project needs, so the application is published **self-contained** (linux-x64) and started with its own host, `./WebApi`.
- The container runs as the non-root user ID 10001 and listens on 8080. There is no HEALTHCHECK instruction and no package manager in the runtime stage.
- The image is for linux-x64 nodes. For Graviton (arm64) nodes change the runtime identifier in the Dockerfile.
- `.dockerignore` excludes `bin/`, `obj/`, `.git/`, `*.md`, IDE files and `launchSettings.json`.
- `appsettings.json` in the repository contains a sample JWT secret. Always override it with `AppSettings__Secret`, which the deployment takes from a Kubernetes Secret.
- Because the database is in-memory, each pod has its own data and a restart loses it. The test user created on startup exists in every pod. Tokens signed by one replica are valid on the others because they share the same secret.

## 6. Cluster setup and kubectl configuration

Create a cluster if you have none:

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodes 2 --node-type t3.medium
```

Install the AWS Load Balancer Controller (see the AWS documentation: create the IAM policy and service account, then install the Helm chart `eks/aws-load-balancer-controller` in `kube-system`).

Configure kubectl:

```bash
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
```

Make sure the worker node role has `AmazonEC2ContainerRegistryReadOnly` so the nodes can pull from ECR.

## 7. Deploy to EKS

```bash
./scripts/deploy-image.sh      # Linux and macOS
scripts\deploy-image.bat       # Windows
```

The script asks for the AWS region, the cluster name, the image URI (full path with registry and tag), the values of the environment variables (`APPSETTINGS_REFRESHTOKENTTL`, `LOGGING_LOGLEVEL_DEFAULT`; Enter to skip uses the defaults 2 and `Information`) and the JWT secret (read without echo). Then it:

1. runs `aws eks update-kubeconfig` and `kubectl cluster-info`;
2. applies `kubernetes/namespace.yaml`;
3. creates the Secret `dotnetcont0block-secrets` with `kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`;
4. replaces the `{{...}}` placeholders (the `.sh` uses `sed -i.bak` with a `|` delimiter and removes the `.bak` copy, then restores the template; the `.bat` renders to a temp file);
5. applies the deployment, service and ingress in that order;
6. waits with `kubectl rollout status deployment/dotnetcont0block -n dotnetcont0block`, shows `kubectl get pods,svc,ingress -n dotnetcont0block` and the load balancer address.

On failure the script prints the rollback commands.

### The manifests

- `kubernetes/namespace.yaml`: Namespace `dotnetcont0block` with the label `name: dotnetcont0block`.
- `kubernetes/deployment.yaml`: Deployment `dotnetcont0block`, 2 replicas, container port 8080, image `"{{IMAGE_URI}}"`, environment variables (placeholders for the settings, `AppSettings__Secret` from the Secret key through `secretKeyRef`), requests 250m CPU and 512Mi memory, limits 500m CPU and 1Gi memory. Liveness and readiness probes are `tcpSocket` on 8080 because the application has no health endpoint.
- `kubernetes/service.yaml`: Service `dotnetcont0block-service`, ClusterIP, port 80 to container port 8080.
- `kubernetes/ingress.yaml`: Ingress `dotnetcont0block-ingress` with `kubernetes.io/ingress.class: alb` and `alb.ingress.kubernetes.io/scheme: internet-facing`, host `dotnetcont0block.example.com`, path `/` (Prefix) to the service on port 80. The ALB health check accepts codes 200 to 404 on `/`, since there is no health endpoint. Replace the host with your own DNS name.

## 8. Configuration management and environment variables

| Variable | Purpose | Where it comes from |
| --- | --- | --- |
| `AppSettings__Secret` | JWT signing secret (credential) | Kubernetes Secret `dotnetcont0block-secrets`, key `AppSettings__Secret` |
| `AppSettings__RefreshTokenTTL` | Refresh token lifetime in days | placeholder `{{APPSETTINGS_REFRESHTOKENTTL}}` |
| `Logging__LogLevel__Default` | Default log level | placeholder `{{LOGGING_LOGLEVEL_DEFAULT}}` |
| `ASPNETCORE_URLS` | Listen address | `http://+:8080` |

The application has no external database, queue or cache, so no connection settings are needed.

## 9. Security considerations and best practices

- Never commit secrets. The JWT secret lives only in the Kubernetes Secret and the shell that runs the scripts. Replace the sample secret in `appsettings.json` and rotate the secret by updating the Secret and running `kubectl rollout restart deployment/dotnetcont0block -n dotnetcont0block`.
- Enable encryption of Kubernetes Secrets at rest with a KMS key on the EKS cluster, and limit access with RBAC.
- The container runs as non-root. Consider `securityContext` settings (`runAsNonRoot`, `readOnlyRootFilesystem`, dropped capabilities) and Pod Security Admission.
- Terminate TLS at the ALB: add `alb.ingress.kubernetes.io/listen-ports` and `alb.ingress.kubernetes.io/certificate-arn` with an ACM certificate.
- The application allows any CORS origin with credentials, and it creates a test user (`test`/`test`) on every start. Review both before exposing it publicly.
- Enable ECR image scanning and use immutable, specific tags instead of `latest` in production.

## 10. Troubleshooting

Pod failures:
```bash
kubectl get pods -n dotnetcont0block
kubectl describe pod <pod> -n dotnetcont0block
kubectl logs <pod> -n dotnetcont0block
```
- `ImagePullBackOff`: wrong image URI, missing repository or tag, or the node role cannot read ECR.
- `CreateContainerConfigError`: the Secret `dotnetcont0block-secrets` is missing or lacks the key `AppSettings__Secret`.
- `CrashLoopBackOff`: read the logs. A node with another CPU architecture than linux-x64 gives an exec format error.
- Probes failing: the TCP probe needs the app listening on 8080. Check `ASPNETCORE_URLS`.

Service issues:
```bash
kubectl get endpoints dotnetcont0block-service -n dotnetcont0block
kubectl port-forward svc/dotnetcont0block-service 8080:80 -n dotnetcont0block
```
Empty endpoints mean no pod is ready or the selector `app: dotnetcont0block` does not match.

Ingress problems:
```bash
kubectl describe ingress dotnetcont0block-ingress -n dotnetcont0block
kubectl logs -n kube-system deployment/aws-load-balancer-controller
```
- No address: the AWS Load Balancer Controller is not installed or lacks IAM permissions, or the subnets lack the `kubernetes.io/role/elb` tag.
- 404 or 503 from the ALB: wrong host header (use the host in the rule) or no ready pods.
- Unhealthy targets: the ALB health check on `/` must return a code in 200-404.

EKS specific: `aws eks update-kubeconfig` errors mean wrong region or cluster name or missing `eks:DescribeCluster`; `Unauthorized` from kubectl means your IAM identity is not mapped in the cluster (access entries or `aws-auth`).

## 11. Scaling and management

- Manual scaling: `kubectl scale deployment/dotnetcont0block --replicas=4 -n dotnetcont0block`. Note that data is in-memory per pod.
- HPA (needs metrics-server):
  ```bash
  kubectl autoscale deployment dotnetcont0block --cpu-percent=70 --min=2 --max=6 -n dotnetcont0block
  kubectl get hpa -n dotnetcont0block
  ```
- Rolling update: push a new tag and run `kubectl set image deployment/dotnetcont0block dotnetcont0block=<new-image-uri> -n dotnetcont0block`, or run the deploy script again. Watch with `kubectl rollout status deployment/dotnetcont0block -n dotnetcont0block`.
- Rollback: `kubectl rollout undo deployment/dotnetcont0block -n dotnetcont0block`; history with `kubectl rollout history deployment/dotnetcont0block -n dotnetcont0block`.
- Node scaling: `eksctl scale nodegroup --cluster my-cluster --name <nodegroup> --nodes 3`, or use Cluster Autoscaler or Karpenter.
- Cleanup: `kubectl delete namespace dotnetcont0block`.

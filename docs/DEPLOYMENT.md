# Deployment guide: Dotnet-Cont-ZeroBlockers on AWS EKS

This guide covers building the container image, running it locally with Docker Compose, and deploying it to Amazon EKS with kubectl.

## 1. Application overview

| Item | Value |
| --- | --- |
| Project | `WebApi.csproj`, `Microsoft.NET.Sdk.Web`, target framework `net6.0` |
| Type | ASP.NET Core Web API (JWT authentication, controllers) |
| Entry point | `Program.cs` (minimal hosting, `WebApplication.CreateBuilder`) |
| Data | Entity Framework Core InMemory provider (data is lost at restart and is not shared between replicas) |
| Port | 8080 (`ASPNETCORE_URLS=http://+:8080`), HTTP only |
| Health endpoint | **None.** The application has no health endpoint and none was added. Kubernetes probes use a TCP check on port 8080. |
| Image / service name | `dotnet-cont-zeroblockers` |

## 2. Prerequisites and system requirements

- Docker 20.10 or later (Docker Desktop or Docker Engine), with at least 2 GB of free memory for the build.
- Docker Compose v2 (`docker compose`) for local runs.
- AWS CLI v2, configured with `aws configure` or SSO.
- kubectl, within one minor version of the cluster.
- eksctl, to create and manage the cluster.
- IAM permissions: `ecr:*` on the repository (create, push), `eks:DescribeCluster` and `eks:ListClusters`, plus the rights to create the cluster with eksctl (CloudFormation, EC2, IAM, EKS). The IAM principal that runs the deployment must be mapped in the cluster (creator of the cluster, an EKS access entry, or `aws-auth`).
- The AWS Load Balancer Controller installed in the cluster (the Ingress uses `kubernetes.io/ingress.class: alb`).
- A Linux amd64 node group (the image is published for `linux-x64`).

Each pod requests 250m CPU and 512Mi memory (limits 500m and 1Gi), so size the nodes for at least two such pods.

## 3. Local setup with Docker Compose

`docker-compose.yml` has one service, `dotnet-cont-zeroblockers`. There is no database or other infrastructure: the application keeps its data in memory.

```bash
# the credential is read from the environment of your shell, it is never stored in a file
export AppSettings__Secret='a-long-random-string-of-your-own'
docker compose up --build
```

The API is then on `http://localhost:8080`. Optional variables: `AppSettings__RefreshTokenTTL` (default 2) and `Logging__LogLevel__Default` (default Information). Compose mounts `appsettings.json` read-only at `/app/appsettings.json` and a named volume `app-data` at `/app/data`.

Stop with `docker compose down`.

## 4. Build and push the image

The scripts run from the repository root and never change directory.

Linux and macOS:

```bash
./scripts/build-push.sh
```

Windows:

```bat
scripts\build-push.bat
```

Both ask for the registry (1 = AWS ECR, 2 = Docker Hub), then the registry's own details (AWS region and account ID, or Docker Hub user name and password), then `IMAGE_TAG` (empty means `latest`). They run `docker build -f Dockerfile -t <registry>/<repo>:<tag> .`, log in, and push. For ECR the script logs in with `aws ecr get-login-password`, and creates the repository `dotnet-cont-zeroblockers` when it is missing. Note the printed image URI: the deploy script asks for it.

## 5. AWS EKS cluster setup and kubectl configuration

Create a cluster, if you have none:

```bash
eksctl create cluster --name my-cluster --region us-east-1 --nodegroup-name workers \
  --node-type t3.medium --nodes 2 --nodes-min 2 --nodes-max 4 --managed
```

Install the AWS Load Balancer Controller (see the AWS documentation: associate the OIDC provider, create the IAM policy and service account, install the Helm chart `eks/aws-load-balancer-controller` in `kube-system`).

Configure kubectl:

```bash
aws eks update-kubeconfig --region us-east-1 --name my-cluster
kubectl cluster-info
kubectl get nodes
```

Nodes pull from ECR through the node IAM role (`AmazonEC2ContainerRegistryReadOnly`, which managed node groups carry by default).

## 6. Deploy

```bash
./scripts/deploy-image.sh        # Linux and macOS
scripts\deploy-image.bat         # Windows
```

The script asks for the AWS region, the EKS cluster name, the full image URI (registry, repository and tag), the values of `AppSettings__RefreshTokenTTL` and `Logging__LogLevel__Default` (Enter keeps the application's default), and the JWT signing secret (`AppSettings__Secret`, hidden in the .sh script; cmd cannot hide input in the .bat script). Then it:

1. configures kubectl with `aws eks update-kubeconfig --region $AWS_REGION --name $CLUSTER_NAME` and checks it with `kubectl cluster-info`;
2. replaces the `{{IMAGE_URI}}`, `{{NAMESPACE}}` and variable placeholders in `kubernetes/deployment.yaml` (the .sh script restores the template when it ends; the .bat script renders a copy in the temp folder);
3. applies `kubernetes/namespace.yaml`;
4. creates the Secret `dotnet-cont-zeroblockers-secrets` with `kubectl create secret generic ... --dry-run=client -o yaml | kubectl apply -f -`;
5. applies `deployment.yaml`, `service.yaml` and `ingress.yaml`, waits with `kubectl rollout status deployment/dotnet-cont-zeroblockers -n dotnet-cont-zeroblockers`, and shows `kubectl get pods,svc,ingress -n dotnet-cont-zeroblockers` and the load balancer address.

Values must not contain the `|` character, which is the sed delimiter.

### The manifests

- `kubernetes/namespace.yaml`: Namespace `dotnet-cont-zeroblockers`, label `name: dotnet-cont-zeroblockers`.
- `kubernetes/deployment.yaml`: Deployment with 2 replicas, one container on port 8080, image `{{IMAGE_URI}}`, environment variables (`ASPNETCORE_URLS`, `AppSettings__RefreshTokenTTL`, `Logging__LogLevel__Default`, and `AppSettings__Secret` from the Secret key `AppSettings__Secret`), resources (requests 250m and 512Mi, limits 500m and 1Gi) and tcpSocket liveness and readiness probes on 8080 (the application has no health endpoint).
- `kubernetes/service.yaml`: Service `dotnet-cont-zeroblockers-service`, ClusterIP, port 80 to container port 8080.
- `kubernetes/ingress.yaml`: Ingress `dotnet-cont-zeroblockers-ingress` with the ALB annotations (`kubernetes.io/ingress.class: alb`, `alb.ingress.kubernetes.io/scheme: internet-facing`, target type ip, health check on `/` accepting 200 to 404 because the application has no health endpoint), host `dotnet-cont-zeroblockers.example.com`, path `/` (Prefix) to the Service on port 80. Replace the host with your own domain and point a DNS record (CNAME) to the ALB address.

Rollback after a failure: `kubectl rollout undo deployment/dotnet-cont-zeroblockers -n dotnet-cont-zeroblockers`.

## 7. Configuration management and environment variables

| Variable | Purpose | Source |
| --- | --- | --- |
| `AppSettings__Secret` | Signs and verifies JWT tokens (credential) | Kubernetes Secret `dotnet-cont-zeroblockers-secrets`, key `AppSettings__Secret`; compose reads it from your shell |
| `AppSettings__RefreshTokenTTL` | Refresh token lifetime in days (default 2) | Placeholder in deployment.yaml |
| `Logging__LogLevel__Default` | Log level (default Information) | Placeholder in deployment.yaml |
| `ASPNETCORE_URLS` | Listening address, `http://+:8080` | Dockerfile and deployment.yaml |

`appsettings.json` in the repository holds a sample secret value. Never use it in a real environment: the environment variable overrides it, and you should replace the repository value as a separate task. The application itself was not changed by this containerization.

## 8. Security considerations and best practices

- The container runs as a non-root user (uid 1001); the runtime stage has no package manager and no extra tools.
- Credentials live only in a Kubernetes Secret and in your shell environment, never in the image, the manifests or the compose file. Prefer AWS Secrets Manager with the Secrets Store CSI driver or External Secrets for production, and enable EKS secrets encryption with KMS.
- Terminate TLS at the ALB: add an ACM certificate with `alb.ingress.kubernetes.io/certificate-arn` and `alb.ingress.kubernetes.io/listen-ports` for 443, and redirect HTTP to HTTPS.
- The application's CORS policy allows any origin with credentials, and a test user (`test`/`test`) is created at start-up by `Program.cs`. Review both before exposing the service publicly.
- Scan images (ECR scan on push), restrict IAM to least privilege and use network policies.
- Use immutable image tags (for example the git commit) rather than `latest`.

## 9. Troubleshooting

Pod failures:

```bash
kubectl get pods -n dotnet-cont-zeroblockers
kubectl describe pod <pod> -n dotnet-cont-zeroblockers
kubectl logs <pod> -n dotnet-cont-zeroblockers
```

- `ImagePullBackOff`: wrong image URI or tag, the ECR repository is in another region or account, or the node role cannot pull from ECR.
- `CrashLoopBackOff`: read the logs. A missing Secret shows as `CreateContainerConfigError`: check `kubectl get secret dotnet-cont-zeroblockers-secrets -n dotnet-cont-zeroblockers`.
- `OOMKilled`: raise the memory limit.
- Probes failing: the probes check TCP port 8080, confirm that `ASPNETCORE_URLS` is `http://+:8080`.

Service issues:

- `kubectl get endpoints dotnet-cont-zeroblockers-service -n dotnet-cont-zeroblockers` must list pod addresses; if empty, the selector `app: dotnet-cont-zeroblockers` or the readiness probe is failing.
- Test from inside: `kubectl port-forward svc/dotnet-cont-zeroblockers-service 8080:80 -n dotnet-cont-zeroblockers`.

Ingress problems:

- No ADDRESS in `kubectl get ingress`: the AWS Load Balancer Controller is not installed or lacks IAM permissions (`kubectl logs -n kube-system deployment/aws-load-balancer-controller`).
- Subnets must be tagged `kubernetes.io/role/elb=1` (public) for an internet-facing ALB.
- 404 from the ALB: send the Host header `dotnet-cont-zeroblockers.example.com` or change the host in the ingress.
- 503 or unhealthy targets: check the pods are Ready and the target group health check.

EKS specific:

- `aws eks update-kubeconfig` fails or kubectl says `Unauthorized`: your IAM identity has no access entry on the cluster, or you use another AWS profile or region.
- Pods Pending: not enough node capacity (`kubectl describe pod`), scale the node group.
- The self-contained image is built for amd64: do not use Graviton (arm64) nodes unless you rebuild with `--build-arg RUNTIME_ID=linux-arm64`.

## 10. Scaling and management

Manual scaling: `kubectl scale deployment/dotnet-cont-zeroblockers --replicas=4 -n dotnet-cont-zeroblockers`.

Because data is in memory, each replica has its own data and users created in one pod are not visible in another. Keep this in mind before scaling.

Horizontal Pod Autoscaler (needs metrics-server):

```bash
kubectl autoscale deployment dotnet-cont-zeroblockers --cpu-percent=70 --min=2 --max=6 -n dotnet-cont-zeroblockers
kubectl get hpa -n dotnet-cont-zeroblockers
```

Node scaling: `eksctl scale nodegroup --cluster my-cluster --name workers --nodes 3`, or install Cluster Autoscaler or Karpenter.

Rolling updates: run the build and deploy scripts with a new tag, or `kubectl set image deployment/dotnet-cont-zeroblockers dotnet-cont-zeroblockers=<new image URI> -n dotnet-cont-zeroblockers`; follow with `kubectl rollout status`.

Rollbacks: `kubectl rollout history deployment/dotnet-cont-zeroblockers -n dotnet-cont-zeroblockers`, then `kubectl rollout undo deployment/dotnet-cont-zeroblockers -n dotnet-cont-zeroblockers` (add `--to-revision=N` for a given revision).

Clean up: `kubectl delete namespace dotnet-cont-zeroblockers`; delete the cluster with `eksctl delete cluster --name my-cluster`.

## 11. .NET notes

- The build stage uses `mcr.microsoft.com/dotnet/sdk:6.0`; the runtime stage is `mcr.microsoft.com/dotnet/runtime:6.0`, as required for this job.
- That runtime image contains only `Microsoft.NETCore.App`, not the `Microsoft.AspNetCore.App` shared framework a `Microsoft.NET.Sdk.Web` project needs. So the Dockerfile publishes **self-contained** (`dotnet publish -c Release -o /app/publish -r linux-x64 --self-contained true`) and the runtime image only supplies the operating system dependencies. The image is therefore larger than a framework-dependent one, and it must be rebuilt to receive .NET runtime patches.
- The restore layer is cached by copying `WebApi.csproj` first; `dotnet publish` then restores and builds, with no separate build step.
- The entry point is `./WebApi`; the application listens on 8080.
- No HEALTHCHECK instruction is in the image, and no health endpoint exists in the application.

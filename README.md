# Wisecow on Kubernetes

Containerisation and deployment of the [Wisecow](https://github.com/nyrahul/wisecow) application on Kubernetes, with an automated CI/CD pipeline (GitHub Actions) and TLS.

Wisecow is a small Bash web server (`wisecow.sh`) that answers every HTTP request on port **4499** with a random `fortune` quote spoken by an ASCII `cowsay` cow. The app itself is unchanged. This repository wraps it with a container image, Kubernetes manifests, a pipeline and TLS termination.

**Repository:** https://github.com/corneliusluuiz94/wisecow
**Image:** `ghcr.io/corneliusluuiz94/wisecow` (public)

---

## What is in this repository

```
wisecow/
├── wisecow.sh                  # The application (original source)
├── Dockerfile                  # Container image definition
├── kind-config.yaml            # Local/CI cluster config (ports 8080 -> 80, 8443 -> 443)
├── k8s/
│   ├── deployment.yaml         # 2 replicas, probes, resource limits
│   ├── service.yaml            # ClusterIP service, port 80 -> 4499
│   └── ingress.yaml            # nginx Ingress with TLS for wisecow.local
├── .github/workflows/
│   └── ci-cd.yml               # Build, push and deploy pipeline
├── scripts/
│   ├── health_monitor.sh       # Problem 2: system health monitoring
│   └── app_health_checker.sh   # Problem 2: application health checker
├── .gitattributes              # Keeps *.sh files on LF line endings
└── .gitignore                  # Excludes certs/, *.key and *.log
```

---

## Problem 1: Containerise and deploy Wisecow

### 1. Docker image

The `Dockerfile` starts from `ubuntu:22.04`, installs `fortune-mod`, `fortunes-min` (the quote data), `cowsay` and `netcat-openbsd`, copies the script in, and runs it as a **non-root user** (UID 10001). `/usr/games` is added to `PATH` because Ubuntu installs `fortune` and `cowsay` there. A `sed` step strips Windows line endings so the script runs even if it was edited on Windows.

Build and run locally:

```bash
docker build -t wisecow:local .
docker run --rm --init -p 4499:4499 wisecow:local
```

Test from a second terminal:

```bash
curl http://127.0.0.1:4499
```

(`--init` makes Ctrl+C stop the container properly, because the script does not handle signals itself. On Windows PowerShell use `curl.exe`.)

> Screenshot: `docs/screenshots/01-docker-curl.png`
> ![Docker run and curl](docs/screenshots/01-docker-curl.png)

### 2. Kubernetes manifests

| File | What it does |
|---|---|
| `k8s/deployment.yaml` | Runs 2 replicas of the image on container port 4499, with TCP readiness and liveness probes and CPU/memory requests and limits. |
| `k8s/service.yaml` | `ClusterIP` Service on port 80 forwarding to pod port 4499. This is how the app is exposed inside the cluster. |
| `k8s/ingress.yaml` | nginx Ingress for host `wisecow.local`, with a `tls:` section that uses the `wisecow-tls` secret. |

The Service selector (`app: wisecow`) matches the pod labels in the Deployment.

### 3. Run it on a local cluster (kind)

Prerequisites: Docker, [kind](https://kind.sigs.k8s.io/), `kubectl`, `openssl`.

```bash
# 1. Create a cluster that maps host ports 8080/8443 to the ingress ports
kind create cluster --name wisecow --config kind-config.yaml

# 2. Deploy the app (the image is public on GHCR, so the cluster can pull it)
kubectl apply -f k8s/deployment.yaml -f k8s/service.yaml
kubectl get pods

# 3. Quick test through the Service
kubectl port-forward svc/wisecow 8080:80
curl http://127.0.0.1:8080          # in another terminal
```

Without internet access, load a locally built image instead: `kind load docker-image ghcr.io/corneliusluuiz94/wisecow:latest --name wisecow`.

> Screenshot: `docs/screenshots/02-kubectl.png`
> ![kubectl get pods,svc,ingress](docs/screenshots/02-kubectl.png)

### 4. TLS

Wisecow speaks plain HTTP, so TLS is **terminated at the Ingress**. The nginx ingress controller holds the certificate and serves HTTPS to clients, then forwards plain HTTP to the Service inside the cluster.

```bash
# Install the ingress controller (kind variant) and wait for it
kubectl apply -f https://kind.sigs.k8s.io/examples/ingress/deploy-ingress-nginx.yaml
kubectl wait --namespace ingress-nginx --for=condition=ready pod \
  --selector=app.kubernetes.io/component=controller --timeout=180s

# Create a self-signed certificate for wisecow.local
mkdir certs
openssl req -x509 -nodes -days 365 -newkey rsa:2048 \
  -keyout certs/tls.key -out certs/tls.crt \
  -subj "/CN=wisecow.local" -addext "subjectAltName=DNS:wisecow.local"

# Store it as a Kubernetes TLS secret and create the Ingress
kubectl create secret tls wisecow-tls --cert=certs/tls.crt --key=certs/tls.key
kubectl apply -f k8s/ingress.yaml
```

Point the hostname at your machine by adding this line to your hosts file
(`/etc/hosts`, or `C:\Windows\System32\drivers\etc\hosts` on Windows, edited as Administrator):

```
127.0.0.1 wisecow.local
```

Then test:

```bash
curl -k -v https://wisecow.local:8443
```

`-k` is needed only because the certificate is self-signed. The `-v` output shows the TLS handshake, `HTTP/1.1 200`, and a `Strict-Transport-Security` header added by nginx. The browser address is `https://wisecow.local:8443`.

The private key and certificate are **never committed** (`certs/` and `*.key` are in `.gitignore`). For a real domain, [cert-manager](https://cert-manager.io/) with Let's Encrypt can issue and renew the certificate automatically instead of using a self-signed one.

> Screenshot: `docs/screenshots/03-https-browser.png`
> ![Wisecow over HTTPS](docs/screenshots/03-https-browser.png)

### 5. CI/CD pipeline

Workflow: `.github/workflows/ci-cd.yml`. It runs on every push to `main`.

**Job 1: `build-and-push`**
1. Checks out the code.
2. Logs in to GitHub Container Registry with the built-in `GITHUB_TOKEN` (no secrets to configure).
3. Builds the Docker image and pushes it with two tags: `latest` and the commit SHA, so every deployment can be traced to a commit.

**Job 2: `deploy`** (runs only if job 1 succeeded)
1. Creates a temporary Kubernetes cluster in the runner using `kind` and `kind-config.yaml`.
2. Installs the ingress-nginx controller and waits for it to be ready.
3. Generates a fresh self-signed certificate and creates the `wisecow-tls` secret. No key is stored in the repository.
4. Pulls the image that job 1 just pushed and loads it into the cluster.
5. Rewrites the image in `k8s/deployment.yaml` to the new commit-SHA tag, applies all manifests, and waits for the rollout to complete.
6. Runs an HTTPS smoke test against the Ingress and fails the pipeline if the app does not answer.

The deploy target is a throw-away `kind` cluster, so the job proves that each commit builds, deploys and serves over TLS, but nothing persists afterwards. To deploy to a persistent cluster (for example EKS, or a VM running k3s), store its kubeconfig as a repository secret, write it to `~/.kube/config` in the deploy job, and drop the `kind` steps. The `kubectl apply` and `rollout status` steps stay the same.

> Screenshot: `docs/screenshots/04-actions.png`
> ![GitHub Actions run](docs/screenshots/04-actions.png)

---

## Problem 2: Scripts (Bash)

Two objectives were chosen: **System Health Monitoring** and **Application Health Checker**. Both live in `scripts/` and were run on Ubuntu 22.04 under WSL2.

```bash
cd scripts
chmod +x *.sh
```

### System health monitor: `scripts/health_monitor.sh`

Checks CPU usage, memory usage, root-disk usage and the number of running processes. Each value is compared with a threshold. Every result is printed with a timestamp and appended to `health_monitor.log`. If any threshold is exceeded, the script prints an `ALERT`, lists the top 5 processes by CPU, and exits with code 1 (otherwise 0).

How it measures:
- **CPU:** two samples of `/proc/stat` one second apart.
- **Memory:** `free`, using (total - available) / total.
- **Disk:** `df /`.
- **Processes:** `ps -e`.

Default thresholds are CPU 80%, memory 80%, disk 80%, processes 300. Override any of them with environment variables:

```bash
./health_monitor.sh                      # defaults
CPU_THRESHOLD=1 ./health_monitor.sh      # force an alert for testing
```

Sample output:

```
2026-11-26 19:53:42 OK:    CPU usage 25%
2026-11-26 19:53:43 OK:    Memory usage 43%
2026-11-26 19:53:43 OK:    Disk usage 1%
2026-11-26 19:53:43 OK:    Process count 28
```

With the threshold lowered:

```
2026-11-26 19:53:56 ALERT: CPU usage 16% exceeds 1%
2026-11-26 19:53:56 OK:    Memory usage 42%
2026-11-26 19:53:56 OK:    Disk usage 1%
2026-11-26 19:53:56 OK:    Process count 28
2026-11-26 19:53:56 Top 5 processes by CPU:
    PID COMMAND         %CPU
    997 bash             2.2
     93 systemd-udevd    0.6
      1 systemd          0.6
    210 unattended-upgr  0.2
    170 wsl-pro-service  0.2
```

The figures describe the Linux environment the script ran in (WSL2), not the host Windows machine.

> Screenshot: `docs/screenshots/05-health-monitor.png`
> ![Health monitor output](docs/screenshots/05-health-monitor.png)

### Application health checker: `scripts/app_health_checker.sh`

Requests a URL with `curl` (5-second timeout) and reads the HTTP status code.

- **UP:** status 200-399.
- **DOWN:** any other status (4xx, 5xx) or no response at all (`000`: timeout, refused connection or DNS failure).

Each result is timestamped, printed and appended to `app_health.log`. With one URL it checks once and exits with 0 (UP) or 1 (DOWN). Give a second argument to repeat the check every N seconds. Set `INSECURE=1` to accept a self-signed certificate.

```bash
./app_health_checker.sh <url> [interval_seconds]

./app_health_checker.sh https://github.com
./app_health_checker.sh http://localhost:9999
INSECURE=1 ./app_health_checker.sh https://wisecow.local:8443
./app_health_checker.sh http://127.0.0.1:8080
./app_health_checker.sh https://wisecow.local:8443 30     # check every 30 seconds
```

Sample output:

```
2026-11-26 19:48:54 https://github.com is UP (HTTP 200)
2026-11-26 19:48:54 http://localhost:9999 is DOWN (HTTP 000)
2026-11-26 19:51:24 https://wisecow.local:8443 is UP (HTTP 200)
2026-11-26 19:48:54 http://127.0.0.1:8080 is DOWN (HTTP 404)
```

The last line shows that the script judges the status code and not just whether something answered. The Ingress only serves the host `wisecow.local`, so a request addressed to `127.0.0.1` gets nginx's default 404 even though the cluster is healthy.

Inside WSL, `wisecow.local` must resolve to `127.0.0.1` (add it to `/etc/hosts` there too).

> Screenshot: `docs/screenshots/06-app-health-checker.png`
> ![App health checker output](docs/screenshots/06-app-health-checker.png)

---

## Notes

- **Line endings:** `.gitattributes` forces LF on `*.sh` so the scripts run on Linux even when edited on Windows.
- **Signals:** `wisecow.sh` does not handle SIGTERM, so use `docker run --init` locally. For Kubernetes, adding `tini` as the image entrypoint would make pods shut down immediately instead of waiting out the grace period.
- **Repository visibility:** the repository and the container image are public.

## Credits

The Wisecow application is by [nyrahul](https://github.com/nyrahul/wisecow). The Dockerfile, Kubernetes manifests, pipeline, TLS setup and scripts in this repository are my own work.

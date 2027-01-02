# Example deployment of WellnessGiftShopExample using GitOps

**English** | [Русский](README.ru.md)

Main application repository: [WelnessGiftShopExample](https://github.com/Intevibe/WelnessGiftShopExample) ([README](https://github.com/Intevibe/WelnessGiftShopExample/blob/master/README.md)).

This repository is an example deployment of the WellnessGiftShopExample application using Ansible and GitOps (Argo CD). The real site will soon be deployed using a similar infrastructure on the `<DOMAIN>` domain; the API will be available at `api.<DOMAIN>`, and the S3 storage at `s3.<DOMAIN>`. In this example, the domain is replaced with a placeholder.

## Deployment

Deployment is split into two sequential stages: initial server and cluster setup is performed by Ansible, while further application delivery is handled by Argo CD following the GitOps model.

### Stage 1. Ansible

The entry point is `Ansible/main_site.yml`. The playbook performs the following steps in sequence:

1. Checks server availability over SSH as the administrative user.
2. During initial setup, connects as `root`, creates an administrative user with `sudo` privileges, adds an SSH key to that user, and verifies key-based login.
3. Configures the server and cluster:
   - `tasks/security.yml` — restricts SSH login (disables root login and password authentication), installs and configures `unattended-upgrades`, `fail2ban`, and time synchronization via NTP;
   - `tasks/firewall.yml` — installs UFW, opens ports `22`, `80`, and `443`, and blocks all other incoming connections;
   - the `k3s` role — installs k3s in `server` mode and enables forwarding traffic for pods;
   - the `wellness_secrets` role — creates the `wellness-shop` namespace and the `welness-secrets` Secret from Ansible Vault data;
   - the `argocd` role — installs Helm, installs Argo CD via a Helm chart, and creates the `gitops-appset` ApplicationSet;
   - the `test_data` role — loads demo data into PostgreSQL and MinIO (can be disabled if needed or run separately with the `test-data` tag).

Parameters are stored in `Ansible/group_vars/all/main.yml`, while secrets are kept in the encrypted file `Ansible/group_vars/all/secrets.yml` (administrative user password, k3s token, Argo CD deploy key, and application secrets). An example inventory is provided in `Ansible/inventory.ini.example`.

### Stage 2. Argo CD and generating applications from configurations

After Argo CD is installed, the `argocd` role creates the `gitops-appset` ApplicationSet. It uses a git generator: Argo CD reads files matching `ArgoCD/*/config.json` from the `main` branch of this repository and generates a separate Application object for each file.

A configuration file describes an application with the following fields:

| Field | Purpose |
| --- | --- |
| `name` | Application name |
| `project` | Argo CD project |
| `namespace` | Target namespace |
| `source_type` | Source type: `git` or `helm` |
| `repo_url`, `revision` | Repository URL and revision |
| `path` | Path to manifests for a git source |
| `chart`, `release_name`, `values_yaml` | Helm chart parameters for a helm source |
| `prune`, `self_heal` | Sync policy |
| `server_side_apply` | Apply via Server-Side Apply |

Based on these fields, the ApplicationSet template generates the Application spec, including `syncPolicy` and automatic synchronization. As a result, three applications are created in the cluster:

- `argocd` (`ArgoCD/argocd/config.json`) — Argo CD itself, Helm source;
- `headlamp` (`ArgoCD/headlamp/config.json`) — Headlamp, Helm source;
- `wellness-gift-shop` (`ArgoCD/welness-gift-shop/config.json`) — the shop application, git source, `k8s/` directory.

Adding a new service only requires creating an `ArgoCD/<name>/config.json` file; no changes to the playbook are needed.

The shop application is described by Kustomize manifests in the `k8s/` directory: namespace, PostgreSQL, MinIO, backend, and frontend. Argo CD syncs them into the `wellness-shop` namespace, providing self-healing (`selfHeal`) and pruning of extra resources (`prune`).

To access the private repository, the `argocd` role provides a deploy key (`argocd.deploy_key`); it is disabled by default.

### Building images and updating `kustomization.yaml`

Backend and frontend images are built in the main repository `WelnessGiftShopExample`. The build is triggered in GitHub Actions (`.github/workflows/ci-cd.yml`) on a push to the `master` branch with changes in the `backend/**` or `frontend/**` directories, as well as manually via `workflow_dispatch`.

The pipeline performs the following steps:

1. `changes` determines which services have changed (`dorny/paths-filter`).
2. `test` runs checks: `go vet ./...` for the backend and `npm ci && npm run lint --if-present` for the frontend.
3. `promote`, for each changed service:
   - builds the image from `backend/Dockerfile` or `frontend/Dockerfile` (a multi-stage build: a Go binary in `alpine` for the backend; Vite/Node build and static file serving via `nginx` with runtime configuration for the frontend) and publishes it to GHCR (`ghcr.io/intevibe/wellness-shop-backend`, `ghcr.io/intevibe/wellness-shop-frontend`) with the `sha-<7 characters of GITHUB_SHA>` tag and GitHub Actions cache;
   - clones the infrastructure repository over SSH using the deploy key from the `GITOPS_SSH_KEY` secret;
   - in the `k8s` directory of the cloned repository, runs `kustomize edit set image ghcr.io/intevibe/wellness-shop-backend=ghcr.io/intevibe/wellness-shop-backend:sha-<short>` (or the corresponding command for the frontend);
   - commits the modified `k8s/kustomization.yaml` as `CI/CD[bot]` with the message `chore(shop): bump backend` or `chore(shop): bump frontend`, then runs `git pull --rebase origin main` and pushes to `main`.

The `k8s/kustomization.yaml` file is the Kustomize entry point for the shop application. It lists the resources (`namespace.yaml`, `postgres.yaml`, `minio.yaml`, `backend.yaml`, `frontend.yaml`) and defines an `images` block that overrides image names and tags in the manifests:

```yaml
images:
  - name: ghcr.io/intevibe/wellness-shop-backend
    newName: ghcr.io/intevibe/wellness-shop-backend
    newTag: sha-cc8a32a
  - name: ghcr.io/intevibe/wellness-shop-frontend
    newName: ghcr.io/intevibe/wellness-shop-frontend
    newTag: sha-cc8a32a
```

The `kustomize edit set image` command changes only the `newTag` of the corresponding service. The `wellness-gift-shop` application in Argo CD tracks the `main` branch of the infrastructure repository and the `k8s` path with automatic synchronization (`selfHeal: true`, `prune: true`). After the pipeline pushes, Argo CD receives the new commit, renders the manifests via Kustomize with the updated tag, and applies them to the cluster; the Deployment performs a rolling update and starts pods with the new image. The unique `sha-<short>` tag ensures the new image is pulled despite `imagePullPolicy: IfNotPresent`.

Thus, the update loop looks like this: a code change in `WelnessGiftShopExample` → image build and publication in GitHub Actions → update of `k8s/kustomization.yaml` in the infrastructure repository → Argo CD sync → Deployment update in the cluster.

### Simulating three subdomains with three ports

In production, the site, API, and S3 storage must be available via separate subdomains: `<DOMAIN>`, `api.<DOMAIN>`, and `s3.<DOMAIN>`, respectively. The test environment does not use an Ingress, so three ports on the `LAN_IP` address play the role of the three subdomains:

| Subdomain in real configuration | Test port | Service in cluster |
| --- | --- | --- |
| `<DOMAIN>` | `30000` | `frontend-service` (`wellness-shop`) |
| `api.<DOMAIN>` | `30088` | `backend-service` (`wellness-shop`) |
| `s3.<DOMAIN>` | `30099` | `minio-db` (`wellness-shop`) |

The address mapping is maintained by the `make _configure-local` command: it compares the values of `MINIO_PUBLIC_ENDPOINT`, `CORS_ALLOWED_ORIGINS`, and `API_URL` in the `welness-secrets` Secret with the addresses `http://<LAN_IP>:30099`, `http://<LAN_IP>:30000`, and `http://<LAN_IP>:30088`; if they differ, the Secret is updated, and the backend and frontend pods are restarted. This way, the test environment reproduces the three-subdomain split without DNS or certificates.

Additionally, in `full-access` mode, ports `30080` (Argo CD) and `30081` (Headlamp) are opened. Traffic follows the chain: `LAN_IP:port` → `forward.py` → `kubectl port-forward` in the container → Service in k3s.

## Cluster architecture

A single-node k3s cluster is deployed on one server. The `wellness-shop` namespace runs:

- `frontend` — the application frontend;
- `backend` — the API;
- `postgres-db` — PostgreSQL 16;
- `minio-db` — S3-compatible MinIO storage.

Services are exposed inside the cluster as `ClusterIP`. PostgreSQL and MinIO use 1 GiB PersistentVolumeClaims on the standard k3s local-path storage. Containers have readiness/liveness probes, requests, and limits. The backend starts after PostgreSQL and MinIO become available thanks to the `wait-postgres` and `wait-minio` init containers. Connection parameters and credentials are passed via the `welness-secrets` Secret.

### Multi-node deployment

The infrastructure supports multi-node deployment. The example inventory (`Ansible/inventory.ini.example`) contains the `[master]` and `[agents]` groups combined into `[servers:children]`. The master-node flag (`k3s.is_master`) is determined by whether the host belongs to the `[master]` group, the master node address (`k3s.master_ip`) is taken from `ansible_host` of the first node in the `[master]` group, and the remaining nodes are installed as agents. For a single-node inventory without a `[master]` group (for example, `test-env/inventory.ini`), the first node in the `[servers]` group is considered the master.

The role installs k3s in `agent` mode with `K3S_URL=https://<master_ip>:6443` and `K3S_TOKEN=<token>`, and in `server` mode on the master node. The shared cluster token is stored in Ansible Vault (`vault_k3s_token`).

The `wellness_secrets`, `argocd`, and `test_data` roles run only on the master node, so Argo CD, secrets, and demo data loading remain in a single instance. The other nodes join the cluster as agents and can accept application workloads.

To deploy on multiple nodes:

- specify the master node in the `[master]` group, the agent nodes in `[agents]`, and the shared `vault_k3s_token` in `secrets.yml`;
- open k3s ports between the nodes (API `6443/tcp`, kubelet `10250/tcp`, VXLAN `8472/udp`, and others according to the k3s documentation) — the current role opens only the basic ports `22`, `80`, and `443` in UFW;
- note that local-path PVCs are bound to a specific node: moving PostgreSQL and MinIO between nodes will require a network StorageClass, and fault tolerance will require replication and scaling the number of replicas;
- if necessary, exclude the master node from application scheduling using a taint or set `nodeSelector`/affinity for workloads.

In this example, the multi-node configuration has not been tested: the cluster is deployed as single-node by default.

## Repository structure

- `Ansible/` — playbook, roles, variables, and Ansible Vault secrets.
- `ArgoCD/` — JSON application configurations for the ApplicationSet.
- `k8s/` — Kustomize manifests for the application (`kustomization.yaml` and resources).
- `docker/minio/` — Dockerfile for the custom MinIO image.
- `test-env/` — test environment ([README](test-env/README.md)).
- `test-data/` — demo data.
- `.devcontainer/`, `.vscode/`, `.github/` — development environment and CI.

## Test environment

The test environment is described in [test-env/README.md](test-env/README.md). It starts a privileged `debian-test` container (Debian 13 with systemd), deploys k3s, Argo CD, Headlamp, and the application inside it, and publishes the services on the local network. It should only be run on a test machine or VM.

```bash
cd test-env
make full          # deploy the environment and load demo data
make full-access   # same + Argo CD and Headlamp with password and token output
make seed          # load demo data into an already deployed cluster
make clean         # stop and remove the environment
```

## Demo credentials

These values are for demonstration purposes and must be replaced in a real environment.

| Purpose | Value |
| --- | --- |
| Ansible Vault password | `passwordExample` |
| k3s token | `k3s_token_example` |
| PostgreSQL: database / user / password | `PostgresDbExample` / `PostgresUserExample` / `PostgresPasswordExample` |
| MinIO: user / password / bucket | `MinioRootUserExample` / `MinioRootPasswordExample` / `images` |
| S3 / CORS / API | `https://s3.<DOMAIN>` / `https://<DOMAIN>` / `https://api.<DOMAIN>` |
| Administrative SSH user / key | `admin_user_example` / `test-env/.ssh/id_test_ansible` |

The default Vault password is set in `test-env/Makefile` (`VAULT_PASSWORD ?= passwordExample`). The Argo CD password (`admin`) and the Headlamp token are generated dynamically:

```bash
k3s kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
k3s kubectl -n headlamp create token headlamp --duration=24h
```

## Main commands

```bash
ansible-vault view --ask-vault-pass Ansible/group_vars/all/secrets.yml
cd Ansible
cp inventory.ini.example inventory.ini
ansible-playbook -i inventory.ini main_site.yml --ask-vault-pass
```

Re-running the playbook is idempotent; for an already deployed cluster, individual tags can be run, for example `--tags test-data`.

## License

This project is licensed under the Apache License 2.0. See [LICENSE](LICENSE) for details.

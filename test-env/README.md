# test-env — disposable test environment

**English** | [Русский](README.ru.md)

> **Warning: the container is privileged.** `debian-test` runs with
> `privileged: true`, `cgroup: host`, and write access to `/sys/fs/cgroup`.
> It uses the host kernel and devices, so it is not isolated like a regular
> container. Run it only on a test machine or VM and only with trusted code.

What changes on the system:

- Docker: image `ansible-test-debian:13`, container `debian-test`, network
  `test-env_default`, volumes `test-env_ssh-host-keys` and `test-env_k3s-data`,
  port `127.0.0.1:2222`.
- Host: `inventory.ini` (if missing), SSH key `test-env/.ssh/id_test_ansible`
  with `.pub` (created automatically on first run), the
  `[127.0.0.1]:2222` entry in `~/.ssh/known_hosts`, files `.run/forward.pid`
  and `.run/forward.log`, and the `forward.py` and `ansible-playbook` processes.
- Container: installs packages, k3s, Argo CD, Headlamp, and the application;
  writes to the host's cgroup hierarchy, uses the host's `/lib/modules`, and
  may load kernel modules.
- `make clean` removes the container, network, volumes, and `.run`, but keeps
  `inventory.ini`, the image, and the `known_hosts` entry.

## Public sources

- Argo CD manifests and configuration:
  `https://github.com/Intevibe/WelnessGiftShopInfrastructureExample`, `main`
  branch (`ArgoCD/*/config.json`, `k8s/`).
- Helm repositories: `https://argoproj.github.io/argo-helm` (`argo-cd`
  10.20.14) and `https://kubernetes-sigs.github.io/headlamp/` (`headlamp`
  0.27.0).
- Installers: `https://get.k3s.io`,
  `https://get.helm.sh/helm-v3.18.4-linux-<arch>.tar.gz`, Debian packages from
  `deb.debian.org` and `debian-security` (including `minio-client`).
- Test data: `test-data/db.tar.gz` (contains `seed.sql`) and
  `test-data/images.tar.gz` (WebP images) from
  `https://raw.githubusercontent.com/Intevibe/WelnessGiftShopInfrastructureExample/main/`.
- Images: `debian:13`, `ghcr.io/intevibe/wellness-shop-frontend:latest`,
  `ghcr.io/intevibe/wellness-shop-backend:latest`,
  `ghcr.io/intevibe/wellness-shop-minio:RELEASE.2025-10-15T17-29-55Z`,
  `postgres:16-alpine`, as well as the Argo CD and Headlamp images from their
  Helm charts.

## Running on Linux

Requirements:

- Linux with systemd and cgroup v2;
- Docker Engine and `docker compose` v2, with the daemon not in rootless mode;
- host kernel modules in `/lib/modules`;
- `make`, `python3`, `ssh`, `ssh-keygen`, `ssh-keyscan`, `iproute2`;
- `ansible-playbook` and the `community.general`, `ansible.posix` collections;
- the SSH key is created automatically at `test-env/.ssh/id_test_ansible` (a
  custom path can be set via `SSH_KEY_FILE=...`); an Ansible Vault password is
  required (default: **passwordExample**);
- free ports `127.0.0.1:2222` and `LAN_IP:30000,30088,30099`
  (+ `30080,30081` for `full-access`), internet access.

```bash
cd test-env
make full           # deploy everything, load test data, and open the app on LAN
make full-access    # same + Argo CD and Headlamp, print password and token
make full-guidance  # show the stages of make full, their commands and descriptions
make seed           # load test data into an already deployed cluster
make clean          # stop and remove the environment
```

`LAN_IP` is detected automatically as the local network address; if needed, set
it manually: `make full LAN_IP=192.168.1.50`. The Ansible Vault password is
already set in the `Makefile` (`VAULT_PASSWORD ?= passwordExample`) and written
to `.run/vault-pass`; it can be overridden via `VAULT_PASSWORD=...` or
`VAULT_ARGS="--vault-password-file ..."`. `make full` executes all stages in
one run and prints the command and description of the current installation
stage, while `make full-guidance` explains in detail what Ansible and the other
stages do. Test data is loaded by the `test_data` role by default.

Once started, the following are available:

- frontend: `http://<LAN_IP>:30000`
- backend: `http://<LAN_IP>:30088`
- MinIO: `http://<LAN_IP>:30099`
- Argo CD: `http://<LAN_IP>:30080` (`full-access`)
- Headlamp: `http://<LAN_IP>:30081` (`full-access`)

## Running on a VM

A regular Linux VM will work: the container uses the VM kernel, and nested
virtualization or KVM is not required. The VM must have the same programs and
internet access as required for running on Linux.

1. Install Docker with Compose, `make`, `python3`, an OpenSSH client,
   `iproute2`, Ansible, and the collections on the VM.
2. Clone the repository and go to `test-env`.
3. The SSH key will be created automatically in `test-env/.ssh/`; you can
   provide your own key via `SSH_KEY_FILE`.
4. Run `make full` or `make full-access`; if there are multiple interfaces,
   specify `LAN_IP=<VM IP on the local network>`.
5. If needed, open the application ports in the VM/hypervisor firewall.

If the VM is behind NAT, forward the ports on the hypervisor or use SSH
tunnels:

```bash
ssh -L 30000:<LAN_IP_VM>:30000 -L 30088:<LAN_IP_VM>:30088 \
    -L 30099:<LAN_IP_VM>:30099 user@<VM_address>
```

Container port `2222` listens only on `127.0.0.1` inside the VM and is not
exposed externally.

## Architecture overview

- Inside the container is Debian 13 with systemd, k3s, Argo CD, and the
  application; provisioning is performed by `../Ansible/main_site.yml`.
- `/sys/fs/cgroup` and `cgroup: host` are required for systemd, `/lib/modules`
  for k3s/UFW, and the `k3s-data` volume stores k3s data on the host
  filesystem.
- Traffic follows the chain: `LAN_IP:port` → `forward.py` → `kubectl port-forward`
  in the container → Service in k3s. Ports are opened only on the LAN, not on
  `0.0.0.0`.
- After installation, test data is loaded by the Ansible `test_data` role: it
  downloads `test-data/db.tar.gz` and `test-data/images.tar.gz` from the public
  repository, applies `seed.sql` to PostgreSQL, and uploads WebP images to
  MinIO. For an already deployed environment, use `make seed`.
- `getty@tty1` is masked in the image so that `agetty` does not call
  `vhangup()` on the host VT.

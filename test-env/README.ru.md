# test-env — одноразовое тестовое окружение

[English](README.md) | **Русский**

> **Внимание: контейнер привилегированный.** `debian-test` запускается с
> `privileged: true`, `cgroup: host` и доступом на запись к `/sys/fs/cgroup`.
> Он использует ядро и устройства хоста, поэтому не изолирован как обычный
> контейнер. Запускайте только на тестовой машине или VM и только доверенный
> код.

Что меняется в системе:

- Docker: образ `ansible-test-debian:13`, контейнер `debian-test`, сеть
  `test-env_default`, volume `test-env_ssh-host-keys` и `test-env_k3s-data`,
  порт `127.0.0.1:2222`.
- Хост: `inventory.ini` (если его нет), SSH-ключ `test-env/.ssh/id_test_ansible`
  с `.pub` (создаётся автоматически при первом запуске), запись
  `[127.0.0.1]:2222` в `~/.ssh/known_hosts`, файлы `.run/forward.pid` и
  `.run/forward.log`, процессы `forward.py` и `ansible-playbook`.
- Контейнер: ставит пакеты, k3s, Argo CD, Headlamp и приложение; пишет в
  cgroup-иерархию хоста, использует `/lib/modules` хоста, может загружать
  модули ядра.
- `make clean` удаляет контейнер, сеть, volume и `.run`, но оставляет
  `inventory.ini`, образ и запись в `known_hosts`.

## Публичные источники

- Манифесты и конфигурация Argo CD:
  `https://github.com/Intevibe/WelnessGiftShopInfrastructureExample`, ветка
  `main` (`ArgoCD/*/config.json`, `k8s/`).
- Helm-репозитории: `https://argoproj.github.io/argo-helm` (`argo-cd`
  10.20.14) и `https://kubernetes-sigs.github.io/headlamp/` (`headlamp`
  0.27.0).
- Установщики: `https://get.k3s.io`,
  `https://get.helm.sh/helm-v3.18.4-linux-<arch>.tar.gz`, пакеты Debian из
  `deb.debian.org` и `debian-security` (включая `minio-client`).
- Тестовые данные: `test-data/db.tar.gz` (внутри `seed.sql`) и
  `test-data/images.tar.gz` (изображения WebP) из
  `https://raw.githubusercontent.com/Intevibe/WelnessGiftShopInfrastructureExample/main/`.
- Образы: `debian:13`, `ghcr.io/intevibe/wellness-shop-frontend:latest`,
  `ghcr.io/intevibe/wellness-shop-backend:latest`,
  `ghcr.io/intevibe/wellness-shop-minio:RELEASE.2025-10-15T17-29-55Z`,
  `postgres:16-alpine`, а также образы Argo CD и Headlamp из их Helm-чартов.

## Запуск на Linux

Нужны:

- Linux с systemd и cgroup v2;
- Docker Engine и `docker compose` v2, демон не в rootless-режиме;
- модули ядра хоста в `/lib/modules`;
- `make`, `python3`, `ssh`, `ssh-keygen`, `ssh-keyscan`, `iproute2`;
- `ansible-playbook` и коллекции `community.general`, `ansible.posix`;
- SSH-ключ создаётся автоматически в `test-env/.ssh/id_test_ansible` (свой
  путь можно задать через `SSH_KEY_FILE=...`); нужен пароль от Ansible Vault
  (по умолчанию **passwordExample**);
- свободные порты `127.0.0.1:2222` и `LAN_IP:30000,30088,30099`
  (+ `30080,30081` для `full-access`), доступ в интернет.

```bash
cd test-env
make full           # развернуть всё, загрузить тестовые данные и открыть приложение в LAN
make full-access    # то же + Argo CD и Headlamp, вывести пароль и токен
make full-guidance  # показать этапы make full, их команды и описания
make seed           # загрузить тестовые данные в уже развёрнутый кластер
make clean          # остановить и удалить окружение
```

`LAN_IP` определяется автоматически как адрес локальной сети, при
необходимости задаётся вручную: `make full LAN_IP=192.168.1.50`. Пароль
Ansible Vault уже задан в `Makefile` (`VAULT_PASSWORD ?= passwordExample`) и
пишется в `.run/vault-pass`; переопределяется через `VAULT_PASSWORD=...` или
`VAULT_ARGS="--vault-password-file ..."`. `make full` выполняет все этапы за
один запуск и выводит команду и описание текущего этапа установки, а
`make full-guidance` подробно рассказывает, что делает Ansible и остальные
этапы. Тестовые данные загружаются ролью `test_data` по умолчанию.

После запуска доступны:

- frontend: `http://<LAN_IP>:30000`
- backend: `http://<LAN_IP>:30088`
- MinIO: `http://<LAN_IP>:30099`
- Argo CD: `http://<LAN_IP>:30080` (`full-access`)
- Headlamp: `http://<LAN_IP>:30081` (`full-access`)

## Запуск на VM

Подойдёт обычная Linux VM: контейнер использует ядро VM, вложенная
виртуализация и KVM не нужны. На VM должны быть те же программы и доступ в
интернет, что и для запуска на Linux.

1. Установите на VM Docker с Compose, `make`, `python3`, OpenSSH-клиент,
   `iproute2`, Ansible и коллекции.
2. Склонируйте репозиторий и перейдите в `test-env`.
3. SSH-ключ создастся сам в `test-env/.ssh/`; свой ключ можно передать через
   `SSH_KEY_FILE`.
4. Запустите `make full` или `make full-access`; при нескольких интерфейсах
   укажите `LAN_IP=<IP VM в локальной сети>`.
5. При необходимости откройте порты приложения в файрволе VM/гипервизора.

Если VM за NAT, пробросьте порты на гипервизоре или используйте SSH-туннели:

```bash
ssh -L 30000:<LAN_IP_VM>:30000 -L 30088:<LAN_IP_VM>:30088 \
    -L 30099:<LAN_IP_VM>:30099 user@<адрес_VM>
```

Порт контейнера `2222` слушается только на `127.0.0.1` внутри VM и наружу не
выставляется.

## Кратко об архитектуре

- Внутри контейнера — Debian 13 с systemd, k3s, Argo CD и приложением;
  провижининг выполняет `../Ansible/main_site.yml`.
- `/sys/fs/cgroup` и `cgroup: host` нужны systemd, `/lib/modules` — для
  k3s/UFW, volume `k3s-data` хранит данные k3s на ФС хоста.
- Трафик идёт по цепочке: `LAN_IP:порт` → `forward.py` → `kubectl port-forward`
  в контейнере → Service в k3s. Порты открываются только в LAN, не на
  `0.0.0.0`.
- Тестовые данные после установки загружает Ansible-роль `test_data`: скачивает
  `test-data/db.tar.gz` и `test-data/images.tar.gz` из публичного репозитория,
  применяет `seed.sql` к PostgreSQL и заливает WebP-изображения в MinIO. Для уже
  развёрнутого окружения используйте `make seed`.
- `getty@tty1` в образе замаскирован, чтобы `agetty` не сделал `vhangup()`
  на VT хоста.

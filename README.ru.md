# Пример развёртывания WellnessGiftShopExample с использованием GitOps

[English](README.md) | **Русский**

Основной репозиторий приложения: [WelnessGiftShopExample](https://github.com/Intevibe/WelnessGiftShopExample) ([README](https://github.com/Intevibe/WelnessGiftShopExample/blob/master/README.ru.md)).

Настоящий репозиторий является примером развёртывания приложения WellnessGiftShopExample с использованием Ansible и GitOps (Argo CD). В ближайшее время реальный сайт будет развёрнут на основе похожей инфраструктуры на домене `<DOMAIN>`; API будет доступен по адресу `api.<DOMAIN>`, S3-хранилище — по адресу `s3.<DOMAIN>`. В примере домен заменён плейсхолдером.

## Развёртывание

Развёртывание разделено на два последовательных этапа: первичная настройка сервера и кластера выполняется Ansible, дальнейшая доставка приложений — Argo CD по модели GitOps.

### Этап 1. Ansible

Точка входа — `Ansible/main_site.yml`. Плейбук последовательно выполняет следующие действия:

1. Проверяет доступность сервера по SSH под административным пользователем.
2. При первичной настройке подключается под `root`, создаёт административного пользователя с правами `sudo`, добавляет ему SSH-ключ и проверяет вход по ключу.
3. Выполняет настройку сервера и кластера:
   - `tasks/security.yml` — ограничение входа по SSH (запрет root и аутентификации по паролю), установка и настройка `unattended-upgrades`, `fail2ban`, синхронизации времени через NTP;
   - `tasks/firewall.yml` — установка UFW, открытие портов `22`, `80`, `443`, запрет остальных входящих соединений;
   - роль `k3s` — установка k3s в режиме `server` и разрешение транзитного трафика для подов;
   - роль `wellness_secrets` — создание namespace `wellness-shop` и Secret `welness-secrets` из данных Ansible Vault;
   - роль `argocd` — установка Helm, установка Argo CD Helm-чартом и создание ApplicationSet `gitops-appset`;
   - роль `test_data` — загрузка демонстрационных данных в PostgreSQL и MinIO (при необходимости отключается или запускается отдельно по тегу `test-data`).

Параметры вынесены в `Ansible/group_vars/all/main.yml`, секреты хранятся в зашифрованном файле `Ansible/group_vars/all/secrets.yml` (пароль административного пользователя, токен k3s, deploy key Argo CD и секреты приложения). Пример inventory приведён в `Ansible/inventory.ini.example`.

### Этап 2. Argo CD и формирование приложений из конфигураций

После установки Argo CD роль `argocd` создаёт ApplicationSet `gitops-appset`. Он использует git-генератор: Argo CD читает из ветки `main` настоящего репозитория файлы по маске `ArgoCD/*/config.json` и на основе каждого файла формирует отдельный объект Application.

Файл конфигурации описывает приложение следующими полями:

| Поле | Назначение |
| --- | --- |
| `name` | имя Application |
| `project` | проект Argo CD |
| `namespace` | целевой namespace |
| `source_type` | тип источника: `git` или `helm` |
| `repo_url`, `revision` | URL репозитория и ревизия |
| `path` | путь к манифестам для git-источника |
| `chart`, `release_name`, `values_yaml` | параметры Helm-чарта для helm-источника |
| `prune`, `self_heal` | политика синхронизации |
| `server_side_apply` | применение через Server-Side Apply |

На основе этих полей шаблон ApplicationSet формирует спецификацию Application, включая `syncPolicy` и автоматическую синхронизацию. В результате в кластере создаются три приложения:

- `argocd` (`ArgoCD/argocd/config.json`) — сам Argo CD, Helm-источник;
- `headlamp` (`ArgoCD/headlamp/config.json`) — Headlamp, Helm-источник;
- `wellness-gift-shop` (`ArgoCD/welness-gift-shop/config.json`) — приложение магазина, git-источник, каталог `k8s/`.

Добавление нового сервиса сводится к созданию файла `ArgoCD/<имя>/config.json`; изменения в плейбуке при этом не требуются.

Приложение магазина описано манифестами Kustomize в каталоге `k8s/`: namespace, PostgreSQL, MinIO, backend и frontend. Argo CD синхронизирует их в namespace `wellness-shop`, обеспечивая самовосстановление (`selfHeal`) и удаление лишних ресурсов (`prune`).

Для доступа к приватному репозиторию в роли `argocd` предусмотрен deploy key (`argocd.deploy_key`); по умолчанию он отключён.

### Сборка образов и обновление `kustomization.yaml`

Образы backend и frontend собираются в основном репозитории `WelnessGiftShopExample`. Сборка запускается в GitHub Actions (`.github/workflows/ci-cd.yml`) при push в ветку `master` с изменениями в каталогах `backend/**` или `frontend/**`, а также вручную через `workflow_dispatch`.

Пайплайн выполняет следующие шаги:

1. `changes` определяет, какие сервисы изменились (`dorny/paths-filter`).
2. `test` запускает проверки: для backend — `go vet ./...`, для frontend — `npm ci && npm run lint --if-present`.
3. `promote` для каждого изменённого сервиса:
   - собирает образ из `backend/Dockerfile` или `frontend/Dockerfile` (многоступенчатая сборка: Go-бинарник в `alpine` для backend; сборка Vite/Node и раздача статики через `nginx` с рантайм-конфигом для frontend) и публикует его в GHCR (`ghcr.io/intevibe/wellness-shop-backend`, `ghcr.io/intevibe/wellness-shop-frontend`) с тегом `sha-<7 символов GITHUB_SHA>` и кэшем GitHub Actions;
   - клонирует инфраструктурный репозиторий по SSH, используя deploy key из секрета `GITOPS_SSH_KEY`;
   - в каталоге `k8s` клонированного репозитория выполняет `kustomize edit set image ghcr.io/intevibe/wellness-shop-backend=ghcr.io/intevibe/wellness-shop-backend:sha-<short>` (или соответствующую команду для frontend);
   - коммитит изменённый `k8s/kustomization.yaml` от имени `CI/CD[bot]` с сообщением `chore(shop): bump backend` или `chore(shop): bump frontend`, после чего делает `git pull --rebase origin main` и push в `main`.

Файл `k8s/kustomization.yaml` является точкой входа Kustomize для приложения магазина. В нём перечислены ресурсы (`namespace.yaml`, `postgres.yaml`, `minio.yaml`, `backend.yaml`, `frontend.yaml`) и задан блок `images`, который заменяет имена и теги образов в манифестах:

```yaml
images:
  - name: ghcr.io/intevibe/wellness-shop-backend
    newName: ghcr.io/intevibe/wellness-shop-backend
    newTag: sha-cc8a32a
  - name: ghcr.io/intevibe/wellness-shop-frontend
    newName: ghcr.io/intevibe/wellness-shop-frontend
    newTag: sha-cc8a32a
```

Команда `kustomize edit set image` изменяет только `newTag` соответствующего сервиса. Приложение `wellness-gift-shop` в Argo CD отслеживает ветку `main` инфраструктурного репозитория и путь `k8s` с автоматической синхронизацией (`selfHeal: true`, `prune: true`). После push пайплайна Argo CD получает новый коммит, рендерит манифесты через Kustomize с обновлённым тегом и применяет их к кластеру; Deployment выполняет rolling update и запускает поды с новым образом. Уникальный тег `sha-<short>` гарантирует загрузку нового образа, несмотря на `imagePullPolicy: IfNotPresent`.

Таким образом, цикл обновления выглядит так: изменение кода в `WelnessGiftShopExample` → сборка и публикация образа в GitHub Actions → обновление `k8s/kustomization.yaml` в инфраструктурном репозитории → синхронизация Argo CD → обновление Deployment в кластере.

### Имитация трёх поддоменов тремя портами

В реальной эксплуатации сайт, API и S3-хранилище должны быть доступны по отдельным поддоменам: `<DOMAIN>`, `api.<DOMAIN>` и `s3.<DOMAIN>` соответственно. В тестовом окружении Ingress не используется, поэтому роль трёх поддоменов выполняют три порта на адресе `LAN_IP`:

| Поддомен в реальной конфигурации | Тестовый порт | Сервис в кластере |
| --- | --- | --- |
| `<DOMAIN>` | `30000` | `frontend-service` (`wellness-shop`) |
| `api.<DOMAIN>` | `30088` | `backend-service` (`wellness-shop`) |
| `s3.<DOMAIN>` | `30099` | `minio-db` (`wellness-shop`) |

Соответствие адресов обеспечивается командой `make _configure-local`: она сравнивает значения `MINIO_PUBLIC_ENDPOINT`, `CORS_ALLOWED_ORIGINS` и `API_URL` в Secret `welness-secrets` с адресами `http://<LAN_IP>:30099`, `http://<LAN_IP>:30000` и `http://<LAN_IP>:30088`; при отличии Secret обновляется, а поды backend и frontend перезапускаются. Таким образом, тестовое окружение воспроизводит разделение на три поддомена без DNS и сертификатов.

Дополнительно в режиме `full-access` открываются порты `30080` (Argo CD) и `30081` (Headlamp). Трафик проходит по цепочке: `LAN_IP:порт` → `forward.py` → `kubectl port-forward` в контейнере → Service в k3s.

## Архитектура кластера

На одном сервере разворачивается single-node кластер k3s. В namespace `wellness-shop` работают:

- `frontend` — фронтенд приложения;
- `backend` — API;
- `postgres-db` — PostgreSQL 16;
- `minio-db` — S3-совместимое хранилище MinIO.

Сервисы опубликованы внутри кластера как `ClusterIP`. PostgreSQL и MinIO используют PersistentVolumeClaim по 1 GiB на стандартном local-path storage k3s. Для контейнеров заданы readiness/liveness-пробы, requests и limits. Backend запускается после доступности PostgreSQL и MinIO благодаря init-контейнерам `wait-postgres` и `wait-minio`. Параметры подключения и учётные данные передаются через Secret `welness-secrets`.

### Развёртывание на несколько нод

Инфраструктура поддерживает развёртывание на нескольких нодах. Пример inventory (`Ansible/inventory.ini.example`) содержит группы `[master]` и `[agents]`, объединённые в `[servers:children]`. Признак мастер-ноды (`k3s.is_master`) определяется по вхождению хоста в группу `[master]`, адрес мастер-ноды (`k3s.master_ip`) берётся из `ansible_host` первой ноды группы `[master]`, остальные ноды устанавливаются как агенты. Для однонодового inventory без группы `[master]` (например, `test-env/inventory.ini`) мастером считается первая нода группы `[servers]`.

Роль устанавливает k3s в режиме `agent` с `K3S_URL=https://<master_ip>:6443` и `K3S_TOKEN=<token>`, а на мастер-ноде — в режиме `server`. Общий токен кластера хранится в Ansible Vault (`vault_k3s_token`).

Роли `wellness_secrets`, `argocd` и `test_data` выполняются только на мастер-ноде, поэтому Argo CD, секреты и загрузка демонстрационных данных остаются в единственном экземпляре. Остальные ноды подключаются к кластеру как агенты и могут принимать рабочие нагрузки приложения.

Для развёртывания на несколько нод необходимо:

- указать в inventory мастер-ноду в группе `[master]`, агентские ноды в `[agents]` и общий `vault_k3s_token` в `secrets.yml`;
- открыть между нодами порты k3s (API `6443/tcp`, kubelet `10250/tcp`, VXLAN `8472/udp` и другие согласно документации k3s) — текущая роль открывает в UFW только базовые порты `22`, `80`, `443`;
- учесть, что PVC на базе local-path привязаны к конкретной ноде: для переноса PostgreSQL и MinIO между нодами потребуется сетевой StorageClass, а для отказоустойчивости — репликация и увеличение числа реплик;
- при необходимости исключить мастер-ноду из планирования приложения с помощью taint или задать `nodeSelector`/affinity для рабочих нагрузок.

В текущем примере multi-node конфигурация не проверялась: по умолчанию кластер разворачивается как single-node.

## Структура репозитория

- `Ansible/` — плейбук, роли, переменные и секреты Ansible Vault.
- `ArgoCD/` — JSON-конфигурации приложений для ApplicationSet.
- `k8s/` — Kustomize-манифесты приложения (`kustomization.yaml` и ресурсы).
- `docker/minio/` — Dockerfile собственного образа MinIO.
- `test-env/` — тестовое окружение ([README](test-env/README.ru.md)).
- `test-data/` — демонстрационные данные.
- `.devcontainer/`, `.vscode/`, `.github/` — среда разработки и CI.

## Тестовое окружение

Тестовое окружение описано в [test-env/README.ru.md](test-env/README.ru.md). Оно поднимает привилегированный контейнер `debian-test` (Debian 13 с systemd), разворачивает в нём k3s, Argo CD, Headlamp и приложение и публикует сервисы в локальной сети. Запускать его следует только на тестовой машине или VM.

```bash
cd test-env
make full          # развернуть окружение и загрузить демонстрационные данные
make full-access   # то же + Argo CD и Headlamp с выводом пароля и токена
make seed          # загрузить демонстрационные данные в уже развёрнутый кластер
make clean         # остановить и удалить окружение
```

## Демонстрационные учётные данные

Значения являются демонстрационными и подлежат замене в реальном окружении.

| Назначение | Значение |
| --- | --- |
| Пароль Ansible Vault | `passwordExample` |
| Токен k3s | `k3s_token_example` |
| PostgreSQL: база / пользователь / пароль | `PostgresDbExample` / `PostgresUserExample` / `PostgresPasswordExample` |
| MinIO: пользователь / пароль / бакет | `MinioRootUserExample` / `MinioRootPasswordExample` / `images` |
| S3 / CORS / API | `https://s3.<DOMAIN>` / `https://<DOMAIN>` / `https://api.<DOMAIN>` |
| Административный SSH-пользователь / ключ | `admin_user_example` / `test-env/.ssh/id_test_ansible` |

Пароль Vault по умолчанию задан в `test-env/Makefile` (`VAULT_PASSWORD ?= passwordExample`). Пароль Argo CD (`admin`) и токен Headlamp выдаются динамически:

```bash
k3s kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
k3s kubectl -n headlamp create token headlamp --duration=24h
```

## Основные команды

```bash
ansible-vault view --ask-vault-pass Ansible/group_vars/all/secrets.yml
cd Ansible
cp inventory.ini.example inventory.ini
ansible-playbook -i inventory.ini main_site.yml --ask-vault-pass
```

Повторный запуск плейбука идемпотентен; для уже развёрнутого кластера можно запускать отдельные теги, например `--tags test-data`.

## Лицензия

Проект распространяется по лицензии Apache License 2.0. Подробнее см. [LICENSE](LICENSE).

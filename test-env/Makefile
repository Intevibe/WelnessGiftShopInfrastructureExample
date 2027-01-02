SHELL := /bin/bash
COMPOSE := docker compose
CURDIR := $(abspath .)
RUN_DIR := .run
FORWARD_PID := $(RUN_DIR)/forward.pid
FORWARD_LOG := $(RUN_DIR)/forward.log

SSH_HOST ?= 127.0.0.1
SSH_PORT ?= 2222
SSH_DIR := $(CURDIR)/.ssh
SSH_KEY_BASE := $(SSH_DIR)/id_test_ansible
SSH_KEY_FILE ?= $(SSH_KEY_BASE).pub
ROOT_PASSWORD ?=
VAULT_PASSWORD ?= passwordExample
VAULT_FILE := $(CURDIR)/$(RUN_DIR)/vault-pass
VAULT_ARGS ?= --vault-password-file $(VAULT_FILE)
LAN_IP ?= $(shell ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i = 1; i <= NF; i++) if ($$i == "src") {print $$(i + 1); exit}}')
KEY_MOUNT := $(if $(filter none /dev/null,$(SSH_KEY_FILE)),/dev/null,$(SSH_KEY_FILE))
ANSIBLE_KEY_ARGS := $(if $(filter /dev/null,$(KEY_MOUNT)),,-e ssh_pub_key_path=$(KEY_MOUNT) -e ssh_priv_key_path=$(patsubst %.pub,%,$(KEY_MOUNT)))

CORE_FORWARDS := 30000:30000 30088:30088 30099:30099
ACCESS_FORWARDS := $(CORE_FORWARDS) 30080:30080 30081:30081
CORE_PORTS := 30000 30088 30099
ACCESS_PORTS := 30000 30088 30099 30080 30081

FULL_DEPS := _up _trust _provision _cluster-ready _configure-local
FULL_RUN ?= 0
GUIDE := [ "$(FULL_RUN)" = 1 ]

DEFAULT_GOAL := help

export ROOT_PASSWORD

.PHONY: help full-guidance full full-access clean seed _up _trust _vault-pass _provision _seed _cluster-ready _configure-local _stop-forward _forward-start _stage-forward _forward-core _forward-access _print-app _print-access
.NOTPARALLEL:

help:
	@printf '%s\n' \
		'Команды тестового окружения:' \
		'  make full           поднять кластер из публичного main и открыть приложение в LAN' \
		'  make full-access    то же + Argo CD и Headlamp, вывести пароль и токен' \
		'  make full-guidance  показать этапы make full, их команды и описания' \
		'  make seed           загрузить тестовые данные в уже развёрнутое окружение' \
		'  make clean          остановить окружение, удалить контейнеры и данные' \
		'  make help           показать эту справку'

full-guidance:
	@printf '%s\n' \
		'Сценарий make full (один запуск; пароль Ansible Vault задан в Makefile: passwordExample):' \
		'' \
		'  1/6  make _up' \
		'       Проверяет LAN_IP, создаёт SSH-ключ test-env/.ssh/id_test_ansible (если его нет),' \
		'       собирает образ ansible-test-debian:13, запускает привилегированный контейнер' \
		'       debian-test и ждёт, пока внутри поднимется sshd.' \
		'       Команда: docker compose build && docker compose up -d' \
		'' \
		'  2/6  make _trust' \
		'       Добавляет ключ хоста контейнера [127.0.0.1]:2222 в ~/.ssh/known_hosts.' \
		'       Команда: ssh-keyscan -p 2222 127.0.0.1' \
		'' \
		'  3/6  make _provision  (Ansible: main_site.yml)' \
		'       Play 0. Проверяет SSH-подключение под admin_user_example; если оно уже' \
		'       работает, помечает хост настроенным и пропускает создание пользователя.' \
		'       Play 1. Если admin_user_example ещё недоступен, подключается под root и' \
		'       создаёт пользователя с sudo, добавляет SSH-ключ из test-env/.ssh/, проверяет' \
		'       вход по ключу и ставит корневые SSL-сертификаты.' \
		'       Play 2. Настраивает сервер и кластер:' \
		'         - security: sshd drop-in (root и вход по паролю выключены),' \
		'           unattended-upgrades, fail2ban и синхронизация времени NTP;' \
		'         - firewall: ставит UFW, открывает 22, 80, 443 и включает его;' \
		'         - k3s: скачивает get.k3s.io, ставит/обновляет k3s server и разрешает' \
		'           транзитный трафик FORWARD для подов;' \
		'         - wellness_secrets: создаёт namespace wellness-shop и Secret' \
		'           welness-secrets из данных Ansible Vault (PostgreSQL, MinIO, CORS, API_URL);' \
		'         - argocd: ставит Helm, разворачивает Argo CD Helm-чартом, создаёт его' \
		'           секреты и применяет ApplicationSet gitops-appset; по нему Argo CD' \
		'           создаёт Application и синхронизирует манифесты из k8s/;' \
		'         - test_data: ждёт готовности deployment postgres-db, minio-db и backend;' \
		'           скачивает test-data/db.tar.gz и test-data/images.tar.gz с GitHub;' \
		'           применяет seed.sql (23 товара) к PostgreSQL через psql в поде;' \
		'           ставит minio-client, через kubectl port-forward создаёт бакет и' \
		'           заливает 23 WebP-изображения, затем удаляет временные файлы.' \
		'       Команда: ansible-playbook -i ../test-env/inventory.ini main_site.yml' \
		'       Пароль Vault берётся из .run/vault-pass (в Makefile: passwordExample).' \
		'       На уже развёрнутом кластере шаг не переустанавливает его, а запускает' \
		'       только роль test_data (--tags test-data).' \
		'' \
		'  4/6  make _cluster-ready' \
		'       Ждёт, пока Argo CD пометит Application wellness-gift-shop как Synced,' \
		'       затем rollout status для frontend, backend, minio-db и postgres-db —' \
		'       то есть пока все поды приложения не станут готовы.' \
		'       Команда: k3s kubectl -n wellness-shop rollout status deployment/<имя>' \
		'' \
		'  5/6  make _configure-local' \
		'       Сравнивает MINIO_PUBLIC_ENDPOINT, CORS_ALLOWED_ORIGINS и API_URL в Secret' \
		'       welness-secrets с адресами LAN_IP (порты 30099, 30000, 30088). Если они' \
		'       отличаются, патчит секрет, удаляет поды backend и frontend и ждёт их перезапуск.' \
		'       Команда: k3s kubectl -n wellness-shop patch secret welness-secrets' \
		'' \
		'  6/6  make _forward-core + _print-app' \
		'       Определяет IP контейнера и шлюз, разрешает LAN-порты в UFW контейнера,' \
		'       запускает kubectl port-forward для frontend-service, backend-service и' \
		'       minio-db, поднимает forward.py на LAN_IP и печатает адреса приложения.' \
		'       Команда: make _forward-core _print-app' \
		'' \
		'  make full-access отличается шагом 6: дополнительно открывает 30080 (Argo CD)' \
		'  и 30081 (Headlamp), печатает логин/пароль Argo CD и токен Headlamp.' \
		'' \
		'  Пароль Vault захардкожен в Makefile (VAULT_PASSWORD ?= passwordExample) и' \
		'  записывается в .run/vault-pass. Переопределить можно через VAULT_PASSWORD=...' \
		'  или VAULT_ARGS="--vault-password-file ...".' \
		'  Тестовые данные загружаются по умолчанию; для готового кластера: make seed.'

full: FULL_TAIL := _forward-core _print-app
full-access: FULL_TAIL := _forward-access _print-app _print-access
full full-access:
	@$(MAKE) --no-print-directory FULL_RUN=1 $(FULL_DEPS) $(FULL_TAIL)

seed: _seed

clean:
	@$(MAKE) --no-print-directory _stop-forward
	@$(COMPOSE) down -v --remove-orphans
	@rm -rf "$(RUN_DIR)"
	@echo "Окружение остановлено, данные удалены."

inventory.ini:
	cp inventory.ini.example inventory.ini

_up: inventory.ini
	@if $(GUIDE); then \
		printf '\n== [1/6] Подготовка контейнера ==\n'; \
		printf 'Что делает: создаёт SSH-ключ, собирает образ, запускает debian-test и ждёт sshd.\n'; \
		printf 'Команда:    docker compose build && docker compose up -d\n'; \
	fi
	@if [[ ! "$(LAN_IP)" =~ ^(10\.|192\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.) ]]; then \
		echo "LAN_IP должен быть адресом локальной сети, сейчас: '$(LAN_IP)'"; \
		echo "Задайте LAN_IP=... вручную."; \
		exit 1; \
	fi
	@if [ "$(KEY_MOUNT)" = "$(SSH_KEY_BASE).pub" ]; then \
		mkdir -p "$(SSH_DIR)"; chmod 700 "$(SSH_DIR)"; \
		if [ ! -s "$(SSH_KEY_BASE)" ]; then \
			rm -f "$(SSH_KEY_BASE).pub"; \
			ssh-keygen -t ed25519 -N '' -C 'test-env' -f "$(SSH_KEY_BASE)" >/dev/null; \
			chmod 600 "$(SSH_KEY_BASE)"; \
			echo "Создан SSH-ключ: $(SSH_KEY_BASE)"; \
		elif [ ! -s "$(SSH_KEY_BASE).pub" ]; then \
			ssh-keygen -y -f "$(SSH_KEY_BASE)" > "$(SSH_KEY_BASE).pub"; \
			chmod 644 "$(SSH_KEY_BASE).pub"; \
		fi; \
	fi
	@if [ "$(KEY_MOUNT)" != "/dev/null" ] && [ ! -s "$(KEY_MOUNT)" ]; then \
		echo "Нет публичного ключа: $(KEY_MOUNT)"; \
		echo "Задайте SSH_KEY_FILE=/путь/к/ключу.pub."; \
		exit 1; \
	fi
	@$(COMPOSE) build
	@SSH_KEY_FILE="$(KEY_MOUNT)" $(COMPOSE) up -d
	@echo "Ожидаем sshd..."
	@ok=0; for i in $$(seq 1 60); do \
		if $(COMPOSE) exec -T debian-test systemctl is-active --quiet ssh 2>/dev/null; then ok=1; break; fi; \
		sleep 1; \
	done; \
	if [ "$$ok" != 1 ]; then echo "sshd не поднялся. Смотрите: docker compose logs"; exit 1; fi

_trust:
	@if $(GUIDE); then \
		printf '\n== [2/6] Доверие SSH-ключу контейнера ==\n'; \
		printf 'Что делает: добавляет ключ хоста контейнера в ~/.ssh/known_hosts.\n'; \
		printf 'Команда:    ssh-keyscan -p 2222 127.0.0.1\n'; \
	fi
	@mkdir -p "$(HOME)/.ssh" && chmod 700 "$(HOME)/.ssh" && touch "$(HOME)/.ssh/known_hosts"
	@ssh-keygen -R "[$(SSH_HOST)]:$(SSH_PORT)" -f "$(HOME)/.ssh/known_hosts" >/dev/null 2>&1 || true
	@ssh-keyscan -p "$(SSH_PORT)" "$(SSH_HOST)" 2>/dev/null >> "$(HOME)/.ssh/known_hosts"

_vault-pass:
	@mkdir -p "$(RUN_DIR)"
	@printf '%s\n' "$(VAULT_PASSWORD)" > "$(VAULT_FILE)"
	@chmod 600 "$(VAULT_FILE)"

_provision: _up _trust _vault-pass
	@if $(GUIDE); then \
		printf '\n== [3/6] Настройка сервера, k3s, Argo CD и тестовых данных ==\n'; \
		printf 'Что делает: настраивает SSH/UFW/k3s/секреты/Argo CD и запускает роль test_data\n'; \
		printf '            (seed.sql в PostgreSQL и изображения в MinIO).\n'; \
		printf 'Команда:    ansible-playbook -i ../test-env/inventory.ini main_site.yml\n'; \
	fi
	@if $(COMPOSE) exec -T debian-test sh -c 'test -f /etc/rancher/k3s/k3s.yaml && k3s kubectl -n argocd get application wellness-gift-shop >/dev/null 2>&1 && k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.MINIO_PUBLIC_ENDPOINT}" | grep -q . && k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.CORS_ALLOWED_ORIGINS}" | grep -q . && k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.API_URL}" | grep -q .'; then \
		echo "Кластер уже развёрнут. Обновляем тестовые данные..."; \
		cd ../Ansible && ansible-playbook -i ../test-env/inventory.ini main_site.yml --tags test-data $(ANSIBLE_KEY_ARGS) $(VAULT_ARGS) || exit $$?; \
	else \
		echo "Первичная настройка через Ansible..."; \
		cd ../Ansible && ansible-playbook -i ../test-env/inventory.ini main_site.yml $(ANSIBLE_KEY_ARGS) $(VAULT_ARGS) || exit $$?; \
	fi

_seed: _up _trust _vault-pass
	@echo "Загрузка тестовых данных через Ansible..."
	@cd ../Ansible && ansible-playbook -i ../test-env/inventory.ini main_site.yml --tags test-data $(ANSIBLE_KEY_ARGS) $(VAULT_ARGS) || exit $$?

_cluster-ready:
	@if $(GUIDE); then \
		printf '\n== [4/6] Ожидание Argo CD и готовности приложения ==\n'; \
		printf 'Что делает: ждёт Synced у Application и rollout deployment frontend/backend/minio/postgres.\n'; \
		printf 'Команда:    k3s kubectl -n wellness-shop rollout status deployment/<имя>\n'; \
	fi
	@echo "Ожидаем синхронизацию Argo CD..."
	@ok=0; for i in $$(seq 1 150); do \
		status=$$($(COMPOSE) exec -T debian-test k3s kubectl -n argocd get application wellness-gift-shop -o jsonpath='{.status.sync.status}' 2>/dev/null | tr -d '\r'); \
		if [ "$$status" = "Synced" ]; then ok=1; break; fi; \
		sleep 2; \
	done; \
	if [ "$$ok" != 1 ]; then echo "Argo CD не синхронизировал wellness-gift-shop"; exit 1; fi
	@$(COMPOSE) exec -T debian-test sh -c 'for d in frontend backend minio-db postgres-db; do k3s kubectl -n wellness-shop rollout status deployment/$$d --timeout=600s || exit 1; done'

_configure-local:
	@if $(GUIDE); then \
		printf '\n== [5/6] Локальные адреса S3, CORS и API ==\n'; \
		printf 'Что делает: прописывает LAN_IP в секрет и перезапускает backend/frontend.\n'; \
		printf 'Команда:    k3s kubectl -n wellness-shop patch secret welness-secrets\n'; \
	fi
	@current=$$($(COMPOSE) exec -T debian-test sh -c 'k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.MINIO_PUBLIC_ENDPOINT}" | base64 -d' 2>/dev/null || true); \
	cors_current=$$($(COMPOSE) exec -T debian-test sh -c 'k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.CORS_ALLOWED_ORIGINS}" | base64 -d' 2>/dev/null || true); \
	api_current=$$($(COMPOSE) exec -T debian-test sh -c 'k3s kubectl -n wellness-shop get secret welness-secrets -o jsonpath="{.data.API_URL}" | base64 -d' 2>/dev/null || true); \
	desired="http://$(LAN_IP):30099"; \
	cors_desired="http://$(LAN_IP):30000"; \
	api_desired="http://$(LAN_IP):30088"; \
	if [ "$$current" != "$$desired" ] || [ "$$cors_current" != "$$cors_desired" ] || [ "$$api_current" != "$$api_desired" ]; then \
		printf '{"stringData":{"MINIO_PUBLIC_ENDPOINT":"%s","CORS_ALLOWED_ORIGINS":"%s","API_URL":"%s"}}\n' "$$desired" "$$cors_desired" "$$api_desired" | \
			$(COMPOSE) exec -T debian-test k3s kubectl -n wellness-shop patch secret welness-secrets --type merge --patch-file /dev/stdin; \
		$(COMPOSE) exec -T debian-test k3s kubectl -n wellness-shop delete pod -l app=backend --ignore-not-found; \
		$(COMPOSE) exec -T debian-test k3s kubectl -n wellness-shop delete pod -l app=frontend --ignore-not-found; \
		$(COMPOSE) exec -T debian-test k3s kubectl -n wellness-shop rollout status deployment/backend --timeout=300s; \
		$(COMPOSE) exec -T debian-test k3s kubectl -n wellness-shop rollout status deployment/frontend --timeout=300s; \
	else \
		echo "Локальные адреса S3, CORS и API уже настроены."; \
	fi

_stop-forward:
	@if [ -f "$(FORWARD_PID)" ]; then \
		pid=$$(cat "$(FORWARD_PID)"); \
		if [ -n "$$pid" ] && grep -qa "forward.py" "/proc/$$pid/cmdline" 2>/dev/null; then kill "$$pid" 2>/dev/null || true; fi; \
		for i in $$(seq 1 20); do kill -0 "$$pid" 2>/dev/null || break; sleep 0.1; done; \
		rm -f "$(FORWARD_PID)"; \
	fi
	@if $(COMPOSE) ps -q debian-test 2>/dev/null | grep -q .; then \
		$(COMPOSE) exec -T debian-test sh -c 'pkill -f "kubectl .*port-forward" 2>/dev/null || true' >/dev/null 2>&1 || true; \
	fi

_forward-core: FORWARD_PAIRS := $(CORE_FORWARDS)
_forward-core: FORWARD_PORTS := $(CORE_PORTS)
_forward-core: _stage-forward _stop-forward _forward-start

_forward-access: FORWARD_PAIRS := $(ACCESS_FORWARDS)
_forward-access: FORWARD_PORTS := $(ACCESS_PORTS)
_forward-access: _stage-forward _stop-forward _forward-start

_stage-forward:
	@if $(GUIDE); then \
		printf '\n== [6/6] Открытие LAN-портов и вывод адресов ==\n'; \
		printf 'Что делает: настраивает ufw, kubectl port-forward и forward.py, печатает URL.\n'; \
		printf 'Команда:    make _forward-core _print-app (или _forward-access для full-access)\n'; \
	fi

_forward-start:
	@container_id=$$($(COMPOSE) ps -q debian-test); \
	container_ip=$$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$$container_id"); \
	gateway=$$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.Gateway}}{{end}}' "$$container_id"); \
	if [ -z "$$container_ip" ] || [ -z "$$gateway" ]; then echo "Не удалось определить адрес контейнера"; exit 1; fi; \
	for port in $(FORWARD_PORTS); do \
		$(COMPOSE) exec -T debian-test ufw allow from "$$gateway" to "$$container_ip" port "$$port" proto tcp comment 'test-env local forward' >/dev/null || exit 1; \
	done; \
	for spec in frontend-service:wellness-shop:30000:80 backend-service:wellness-shop:30088:80 minio-db:wellness-shop:30099:9000 argocd-server:argocd:30080:80 headlamp:headlamp:30081:80; do \
		IFS=: read -r service ns port target <<< "$$spec"; \
		echo " $(FORWARD_PORTS) " | grep -q " $$port " || continue; \
		$(COMPOSE) exec -T -d debian-test sh -c "exec k3s kubectl -n $$ns port-forward --address $$container_ip svc/$$service $$port:$$target >/tmp/test-env-pf-$$port.log 2>&1" >/dev/null; \
	done; \
	mkdir -p "$(RUN_DIR)"; \
	nohup python3 "$(CURDIR)/forward.py" --bind "$(LAN_IP)" --target "$$container_ip" --ports $(FORWARD_PAIRS) \
		>"$(FORWARD_LOG)" 2>&1 </dev/null & echo $$! > "$(FORWARD_PID)"; \
	ok=0; for i in $$(seq 1 75); do \
		if ! kill -0 "$$(cat "$(FORWARD_PID)")" 2>/dev/null; then break; fi; \
		ok=1; \
		for port in $(FORWARD_PORTS); do \
			(echo >/dev/tcp/$(LAN_IP)/"$$port") 2>/dev/null || ok=0; \
			docker exec "$$container_id" sh -c "ss -ltn | grep -qE '[:.]$$port[[:space:]]'" 2>/dev/null || ok=0; \
		done; \
		[ "$$ok" = 1 ] && break; \
		sleep 0.2; \
	done; \
	if [ "$$ok" != 1 ]; then \
		echo "Не удалось открыть LAN-порты:"; \
		cat "$(FORWARD_LOG)"; \
		for port in $(FORWARD_PORTS); do docker exec "$$container_id" sh -c "cat /tmp/test-env-pf-$$port.log 2>/dev/null" || true; done; \
		exit 1; \
	fi

_print-app:
	@printf '\nПриложение доступно только в LAN (%s):\n' "$(LAN_IP)"
	@printf '  frontend: http://%s:30000\n' "$(LAN_IP)"
	@printf '  backend:  http://%s:30088  (Swagger: /swagger/index.html)\n' "$(LAN_IP)"
	@printf '  MinIO S3: http://%s:30099\n' "$(LAN_IP)"

_print-access:
	@printf '\nАдминистрирование доступно только в LAN (%s):\n' "$(LAN_IP)"
	@printf '  Argo CD:  http://%s:30080\n' "$(LAN_IP)"
	@printf '  login:    admin\n'
	@printf '  password: '; $(COMPOSE) exec -T debian-test sh -c 'k3s kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d'; printf '\n'
	@printf '  Headlamp: http://%s:30081\n' "$(LAN_IP)"
	@printf '  token:    '; $(COMPOSE) exec -T debian-test k3s kubectl -n headlamp create token headlamp --duration=24h | tr -d '\r\n'; printf '\n'

#!/bin/bash
set -euo pipefail

# Ключи хоста храним в volume, чтобы known_hosts не ломался при пересоздании контейнера.
KEY_DIR=/etc/ssh/host_keys
mkdir -p "$KEY_DIR" /run/sshd /root/.ssh
chmod 700 /root/.ssh

for type in ed25519 rsa; do
  key="$KEY_DIR/ssh_host_${type}_key"
  if [ ! -f "$key" ]; then
    ssh-keygen -q -t "$type" -N "" -f "$key"
  fi
  ln -sf "$key" "/etc/ssh/ssh_host_${type}_key"
  ln -sf "${key}.pub" "/etc/ssh/ssh_host_${type}_key.pub"
done
chmod 600 "$KEY_DIR"/ssh_host_*_key

# Публичный ключ из bind-mount (Makefile кладёт ~/.ssh/id_ed25519.pub, либо /dev/null).
rm -f /root/.ssh/authorized_keys
if [ -f /run/test-env/authorized_key ] && [ -s /run/test-env/authorized_key ]; then
  install -m 600 -o root -g root /run/test-env/authorized_key /root/.ssh/authorized_keys
fi

# Первичный доступ: пароль root (ROOT_PASSWORD=...) и/или ключ (SSH_KEY_FILE=...).
# Файл 99-... идёт после 10-hardening.conf плейбука, поэтому после прогона
# PermitRootLogin no / PasswordAuthentication no из плейбука имеют приоритет.
DROPIN=/etc/ssh/sshd_config.d/99-test-env.conf
AUTH_PASSWORD=no

if [ -n "${ROOT_PASSWORD:-}" ]; then
  printf 'root:%s\n' "$ROOT_PASSWORD" | chpasswd
  AUTH_PASSWORD=yes
elif [ ! -s /root/.ssh/authorized_keys ]; then
  ROOT_PASSWORD="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 || true)"
  printf 'root:%s\n' "$ROOT_PASSWORD" | chpasswd
  printf '%s\n' "$ROOT_PASSWORD" > /run/test-env-root-password
  printf '>>> Ключ не передан, сгенерирован пароль root: %s\n' "$ROOT_PASSWORD" >&2
  AUTH_PASSWORD=yes
fi

if [ "$AUTH_PASSWORD" = yes ]; then
  cat > "$DROPIN" <<'EOF'
PermitRootLogin yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
EOF
else
  # '*' = пароль не задан, но аккаунт не заблокирован (с '!' PAM не пустит по ключу).
  usermod -p '*' root
  cat > "$DROPIN" <<'EOF'
PermitRootLogin prohibit-password
PasswordAuthentication no
KbdInteractiveAuthentication no
EOF
fi

# systemd в контейнере требует непустой machine-id.
if [ ! -s /etc/machine-id ]; then
  systemd-machine-id-setup >/dev/null 2>&1 || true
fi

exec "$@"

#!/usr/bin/env bash
# Prepare persistent SSH host keys and authorized_keys, then run sshd.
set -euo pipefail

HOST_KEY_DIR="/home/dev/.ssh-host-keys"
HOST_KEY="${HOST_KEY_DIR}/ssh_host_ed25519_key"
SSH_DIR="/home/dev/.ssh"
AUTH_SRC="/etc/devbox-ssh/authorized_keys"
AUTH_DST="${SSH_DIR}/authorized_keys"

mkdir -p "${HOST_KEY_DIR}" "${SSH_DIR}"
chmod 0755 /home/dev
chmod 0700 "${HOST_KEY_DIR}" "${SSH_DIR}"

if [[ ! -f "${HOST_KEY}" ]]; then
  ssh-keygen -t ed25519 -f "${HOST_KEY}" -N "" -C "devbox-host-key" >/dev/null
fi
chmod 0600 "${HOST_KEY}"
if [[ -f "${HOST_KEY}.pub" ]]; then
  chmod 0644 "${HOST_KEY}.pub"
fi

if [[ ! -f "${AUTH_SRC}" ]]; then
  echo "missing ${AUTH_SRC}" >&2
  exit 1
fi
cp "${AUTH_SRC}" "${AUTH_DST}"
chmod 0600 "${AUTH_DST}"
chmod 0700 "${SSH_DIR}"

exec /usr/sbin/sshd -D -e -f /etc/ssh/sshd_config_devbox

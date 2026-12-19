#!/usr/bin/env bash
set -euo pipefail

if [[ -z ${SSH_PUBLIC_KEY:-} ]]; then
  echo 'SSH_PUBLIC_KEY is required' >&2
  exit 1
fi

install -d -m 0700 -o dev -g dev /home/dev/.ssh
install -d -m 02770 -o dev -g dev /home/dev/.omp /workspace
install -d -m 02770 -o dev -g dev /home/dev/.omp/exports
install -d -m 0700 -o root -g root /etc/ssh/runtime-host-keys
cp /etc/ssh/host-keys/ssh_host_ed25519_key /etc/ssh/runtime-host-keys/ssh_host_ed25519_key
chmod 0600 /etc/ssh/runtime-host-keys/ssh_host_ed25519_key
printf '%s\n' "$SSH_PUBLIC_KEY" > /home/dev/.ssh/authorized_keys
chown dev:dev /home/dev/.ssh/authorized_keys
chmod 0600 /home/dev/.ssh/authorized_keys

if [[ -n ${ANTHROPIC_API_KEY:-} ]]; then
  install -d -m 0700 -o dev -g dev /home/dev/.omp/agent
  printf 'ANTHROPIC_API_KEY=%s\n' "$ANTHROPIC_API_KEY" > /home/dev/.omp/agent/.env
  chown dev:dev /home/dev/.omp/agent/.env
  chmod 0600 /home/dev/.omp/agent/.env
fi

for key in /etc/ssh/host-keys/ssh_host_*_key; do
  [[ -f $key ]] || { echo "Missing SSH host key in /etc/ssh/host-keys" >&2; exit 1; }
done

exec /init "$@"

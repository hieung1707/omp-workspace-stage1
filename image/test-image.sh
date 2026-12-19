#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
IMAGE=${IMAGE:-omp-workspace:test}
NAME="omp-workspace-test-$$"
TMP=$(mktemp -d)
cleanup() {
  if [[ ${TEST_FAILED:-1} == 1 ]]; then
    docker logs --tail 80 "$NAME" >&2 2>&1 || true
  fi
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT

mkdir -p "$TMP/host-keys" "$TMP/reports" "$TMP/omp/agent"
ssh-keygen -q -t ed25519 -N '' -f "$TMP/host-keys/ssh_host_ed25519_key"
chmod 0640 "$TMP/host-keys/ssh_host_ed25519_key"
echo '<html>report fixture</html>' > "$TMP/reports/report.html"
echo '# Markdown fixture' > "$TMP/reports/report.md"
echo 'credential fixture' > "$TMP/omp/agent/agent.db"

docker build -t "$IMAGE" "$ROOT/images/workspace"
docker run -d --name "$NAME" \
  -e SSH_PUBLIC_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest test' \
  -e ANTHROPIC_API_KEY='image-test-provider-secret' \
  -p 127.0.0.1::22 -p 127.0.0.1::7681 -p 127.0.0.1::8080 \
  -v "$TMP/host-keys:/etc/ssh/host-keys:ro" \
  -v "$TMP/reports:/reports:ro" \
  -v "$TMP/omp:/home/dev/.omp" \
  "$IMAGE" >/dev/null

port() { docker port "$NAME" "$1/tcp" | sed 's/.*://'; }
for _ in $(seq 1 45); do
  if curl -fsS "http://127.0.0.1:$(port 8080)/report.html" >/dev/null 2>&1 && curl -fsS "http://127.0.0.1:$(port 7681)/" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done

[[ $(docker exec "$NAME" omp --version) == *19.8.4* ]]
docker exec --user dev "$NAME" bash -c 'tr "\0" "\n" < /proc/$(pgrep -x ttyd)/environ' > "$TMP/ttyd-env"
grep -q '^ANTHROPIC_API_KEY=image-test-provider-secret$' "$TMP/ttyd-env"
grep -q '^HOME=/home/dev$' "$TMP/ttyd-env"
grep -q '^USER=dev$' "$TMP/ttyd-env"
[[ $(docker exec "$NAME" stat -c '%a' /home/dev/.omp/agent/.env) == 600 ]]
curl -fsS "http://127.0.0.1:$(port 8080)/report.html" -o "$TMP/report-response.html"
grep -q 'report fixture' "$TMP/report-response.html"
curl -fsS "http://127.0.0.1:$(port 7681)/" -o "$TMP/terminal-response.html"
grep -qi 'ttyd\|terminal' "$TMP/terminal-response.html"
nc -z 127.0.0.1 "$(port 22)"
[[ $(docker exec "$NAME" stat -c '%a' /etc/ssh/runtime-host-keys/ssh_host_ed25519_key) == 600 ]]
[[ $(curl -sSI "http://127.0.0.1:$(port 8080)/report.md" | tr -d '\r' | grep -i '^Content-Type:') == *'text/markdown'* ]]

[[ $(docker exec "$NAME" /usr/sbin/sshd -T -f /etc/ssh/sshd_config | grep '^passwordauthentication ') == 'passwordauthentication no' ]]
if ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no -o PreferredAuthentications=password -o ConnectTimeout=3 -p "$(port 22)" dev@127.0.0.1 true >/dev/null 2>&1; then
  echo 'FAIL: password SSH unexpectedly succeeded' >&2
  exit 1
fi

status=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$(port 8080)/agent.db")
[[ $status == 404 ]]
status=$(curl --path-as-is -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$(port 8080)/../home/dev/.omp/agent/agent.db")
[[ $status =~ ^(400|404)$ ]]

for service in sshd ttyd; do
  docker exec "$NAME" /command/s6-svc -k "/run/service/$service"
  sleep 3
  docker exec "$NAME" /command/s6-svstat "/run/service/$service" | grep -q '^up '
done
nc -z 127.0.0.1 "$(port 22)"
curl -fsS "http://127.0.0.1:$(port 7681)/" >/dev/null

docker stop -t 10 "$NAME" >/dev/null
[[ $(docker inspect -f '{{.State.ExitCode}}' "$NAME") == 0 ]]
TEST_FAILED=0
echo 'PASS: omp version, SSH, ttyd, reports isolation, supervision and graceful shutdown'

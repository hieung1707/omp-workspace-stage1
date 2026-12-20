#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
if [[ $(basename "$SCRIPT_DIR") == image ]]; then
  ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
  DOCKERFILE="$ROOT/image/Dockerfile"
  CONTEXT="$ROOT/image"
  PUBLISHER_ROOT="$ROOT"
  DEPLOYMENT_ROOT=${OMPWEB_DEPLOYMENT_ROOT:-$ROOT/../ompweb-deployment}
else
  ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
  DOCKERFILE="$ROOT/images/workspace/Dockerfile"
  CONTEXT="$ROOT/images/workspace"
  PUBLISHER_ROOT=${OMPWEB_PUBLISHER_ROOT:-$ROOT/../ompweb-image}
fi
WORKFLOW="$PUBLISHER_ROOT/.github/workflows/build.yml"
if [[ $DOCKERFILE == */images/workspace/Dockerfile ]]; then
  OTHER_DOCKERFILE="$PUBLISHER_ROOT/image/Dockerfile"
else
  OTHER_DOCKERFILE="$DEPLOYMENT_ROOT/images/workspace/Dockerfile"
fi

fail() { echo "FAIL: $*" >&2; exit 1; }
require() { grep -Fq -- "$2" "$1" || fail "$1 lacks: $2"; }

[[ $DOCKERFILE != "$OTHER_DOCKERFILE" ]] || fail 'publisher context was not resolved'
if [[ -f $OTHER_DOCKERFILE ]]; then
  cmp -s "$DOCKERFILE" "$OTHER_DOCKERFILE" || fail 'workspace Dockerfiles differ'
elif [[ ${OMPWEB_REQUIRE_PARITY:-1} == 1 ]]; then
  fail "parity Dockerfile is missing: $OTHER_DOCKERFILE"
else
  echo "SKIP: Dockerfile parity disabled; sibling not present at $OTHER_DOCKERFILE"
fi

for arg in OMPWEB_RUNNER_TAG OMPWEB_RUNNER_SHA256 OMPWEB_WEB_TAG OMPWEB_WEB_SHA256; do
  grep -Fxq "ARG $arg" "$DOCKERFILE" || fail "$arg must be required without a default"
done
require "$DOCKERFILE" '[[ $TARGETARCH == amd64 ]]'
require "$DOCKERFILE" '^v19\.8\.4-int\.[0-9]{12}\.g[0-9a-f]{7}$'
require "$DOCKERFILE" '^web-v0\.8\.0-int\.[0-9]{12}\.g[0-9a-f]{7}$'
[[ $(grep -Fc '[[ $OMPWEB_RUNNER_SHA256 =~ ^[0-9a-f]{64}$ ]]' "$DOCKERFILE") == 1 ]]
[[ $(grep -Fc '[[ $OMPWEB_WEB_SHA256 =~ ^[0-9a-f]{64}$ ]]' "$DOCKERFILE") == 1 ]]
for asset in ompweb-omp-linux-x64 ompweb-omp.sha256 ompweb-omp.json ompweb-linux-x64.tar.gz ompweb-linux-x64.tar.gz.sha256 ompweb-build.json; do
  require "$DOCKERFILE" "/${asset}"
done
require "$DOCKERFILE" 'echo "${OMPWEB_RUNNER_SHA256}  /tmp/ompweb-omp-linux-x64" | sha256sum -c -'
require "$DOCKERFILE" 'echo "${OMPWEB_WEB_SHA256}  /tmp/ompweb-linux-x64.tar.gz" | sha256sum -c -'
require "$DOCKERFILE" 'mv /tmp/ompweb-linux-x64 /opt/ompweb'
require "$DOCKERFILE" 'install -m 0755 /tmp/ompweb-omp-linux-x64 /opt/ompweb/ompweb-omp'
require "$DOCKERFILE" '/opt/ompweb/build-info.json'
require "$DOCKERFILE" 'https://nodejs.org/dist/v24.13.0/${node_archive}'
require "$DOCKERFILE" 'e798599612f4bb71333a3397ab0d095fd62214e115aea45aa858a145fc72d67e'
require "$DOCKERFILE" 'install -m 0755 /tmp/node-v24.13.0-linux-x64/bin/node /usr/local/bin/node'
require "$DOCKERFILE" 'rm -f /tmp/ompweb-omp-linux-x64'
! grep -Eq '^ARG OMPWEB_(RUNNER|WEB)_(TAG|SHA256)=|releases/(download/(latest|main)|latest/download)' "$DOCKERFILE" || fail 'moving ompweb release reference found'
! grep -Fq 'user/contents.d/ompweb' "$DOCKERFILE" || fail 'ompweb must not join the main s6 bundle'
require "$DOCKERFILE" 'PI_INSTALL_DIR=/usr/local/bin sh /tmp/omp-install'
require "$DOCKERFILE" 'ENTRYPOINT ["/usr/local/bin/workspace-entrypoint"]'

[[ -f $WORKFLOW ]] || fail 'publisher workflow is missing'
require "$WORKFLOW" 'workflow_dispatch:'
for input in runner_tag runner_sha256 web_tag web_sha256; do
  grep -A3 -Fq "      $input:" "$WORKFLOW" || fail "workflow input $input is missing"
  grep -A3 -F "      $input:" "$WORKFLOW" | grep -Fq 'required: true' || fail "workflow input $input must be required"
done
require "$WORKFLOW" 'context: ./image'
require "$WORKFLOW" 'platforms: linux/amd64'
require "$WORKFLOW" 'push: true'
require "$WORKFLOW" 'tags: ghcr.io/hieung1707/omp-workspace:${{ steps.image-tag.outputs.tag }}'
require "$WORKFLOW" 'org.opencontainers.image.revision=${{ github.sha }}'
require "$WORKFLOW" 'digest: ${{ steps.build.outputs.digest }}'
! grep -Eq '^  push:|branches:|releases/(download/(latest|main)|latest/download)' "$WORKFLOW" || fail 'workflow uses a moving trigger or release ref'

if [[ ${OMPWEB_IMAGE_RUNTIME:-0} != 1 ]]; then
  echo 'PASS: immutable image inputs, artifact verification, paths, provenance, parity and GHCR workflow contract'
  exit 0
fi

for var in OMPWEB_RUNNER_TAG OMPWEB_RUNNER_SHA256 OMPWEB_WEB_TAG OMPWEB_WEB_SHA256; do
  [[ -n ${!var:-} ]] || fail "$var is required for runtime image tests"
done
[[ $OMPWEB_RUNNER_TAG =~ ^v19\.8\.4-int\.[0-9]{12}\.g[0-9a-f]{7}$ ]] || fail 'runtime runner tag is mutable or malformed'
[[ $OMPWEB_WEB_TAG =~ ^web-v0\.8\.0-int\.[0-9]{12}\.g[0-9a-f]{7}$ ]] || fail 'runtime web tag is mutable or malformed'
[[ $OMPWEB_RUNNER_SHA256 =~ ^[0-9a-f]{64}$ ]] || fail 'runtime runner digest is malformed'
[[ $OMPWEB_WEB_SHA256 =~ ^[0-9a-f]{64}$ ]] || fail 'runtime web digest is malformed'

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

build_args=(
  --build-arg "OMPWEB_RUNNER_TAG=$OMPWEB_RUNNER_TAG"
  --build-arg "OMPWEB_RUNNER_SHA256=$OMPWEB_RUNNER_SHA256"
  --build-arg "OMPWEB_WEB_TAG=$OMPWEB_WEB_TAG"
  --build-arg "OMPWEB_WEB_SHA256=$OMPWEB_WEB_SHA256"
)
for omitted in OMPWEB_RUNNER_TAG OMPWEB_RUNNER_SHA256 OMPWEB_WEB_TAG OMPWEB_WEB_SHA256; do
  candidate_args=()
  for supplied in OMPWEB_RUNNER_TAG OMPWEB_RUNNER_SHA256 OMPWEB_WEB_TAG OMPWEB_WEB_SHA256; do
    [[ $supplied == "$omitted" ]] || candidate_args+=(--build-arg "$supplied=${!supplied}")
  done
  if docker build --platform linux/amd64 -t "$IMAGE-missing-$omitted" "${candidate_args[@]}" "$CONTEXT" >"$TMP/missing-$omitted.log" 2>&1; then
    fail "Docker build succeeded without $omitted"
  fi
  grep -Fq "$omitted must be" "$TMP/missing-$omitted.log" || fail "$omitted build did not fail at contract validation"
done
for mutable in OMPWEB_RUNNER_TAG=latest OMPWEB_WEB_TAG=main; do
  name=${mutable%%=*}
  value=${mutable#*=}
  if docker build --platform linux/amd64 -t "$IMAGE-moving-$name" \
    --build-arg "OMPWEB_RUNNER_TAG=$([[ $name == OMPWEB_RUNNER_TAG ]] && echo "$value" || echo "$OMPWEB_RUNNER_TAG")" \
    --build-arg "OMPWEB_RUNNER_SHA256=$OMPWEB_RUNNER_SHA256" \
    --build-arg "OMPWEB_WEB_TAG=$([[ $name == OMPWEB_WEB_TAG ]] && echo "$value" || echo "$OMPWEB_WEB_TAG")" \
    --build-arg "OMPWEB_WEB_SHA256=$OMPWEB_WEB_SHA256" \
    "$CONTEXT" >"$TMP/moving-$name.log" 2>&1; then
    fail "Docker build accepted $mutable"
  fi
  grep -Fq "$name must be an immutable" "$TMP/moving-$name.log" || fail "$mutable build did not fail at contract validation"
done

docker build --platform linux/amd64 -t "$IMAGE" "${build_args[@]}" "$CONTEXT"
[[ $(docker image inspect -f '{{.Architecture}}' "$IMAGE") == amd64 ]]
[[ $(docker image inspect -f '{{json .Config.Entrypoint}}' "$IMAGE") == '["/usr/local/bin/workspace-entrypoint"]' ]]

mkdir -p "$TMP/host-keys" "$TMP/reports" "$TMP/omp/agent"
ssh-keygen -q -t ed25519 -N '' -f "$TMP/host-keys/ssh_host_ed25519_key"
chmod 0640 "$TMP/host-keys/ssh_host_ed25519_key"
echo '<html>report fixture</html>' > "$TMP/reports/report.html"
echo '# Markdown fixture' > "$TMP/reports/report.md"
echo 'credential fixture' > "$TMP/omp/agent/agent.db"

docker run -d --name "$NAME" \
  -e SSH_PUBLIC_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITest test' \
  -e ANTHROPIC_API_KEY='image-test-provider-secret' \
  -p 127.0.0.1::22 -p 127.0.0.1::7681 -p 127.0.0.1::8080 \
  -v "$TMP/host-keys:/etc/ssh/host-keys:ro" \
  -v "$TMP/reports:/reports:ro" \
  -v "$TMP/omp:/home/dev/.omp" \
  "$IMAGE" >/dev/null

[[ $(docker exec --user dev "$NAME" /usr/local/bin/node --version) == v24.13.0 ]]
[[ $(docker exec --user dev "$NAME" stat -c '%a' /opt/ompweb/ompweb) == 755 ]]
[[ $(docker exec --user dev "$NAME" stat -c '%a' /opt/ompweb/ompweb-omp) == 755 ]]
if docker exec --user dev "$NAME" cmp -s /usr/local/bin/omp /opt/ompweb/ompweb-omp; then
  fail 'custom runner is the stock omp binary'
fi
! docker exec --user dev "$NAME" test -e /etc/s6-overlay/s6-rc.d/user/contents.d/ompweb || fail 'ompweb joined the main s6 user bundle'
[[ -z $(docker exec --user dev "$NAME" find /tmp /opt/ompweb -type f \( -name '*.tar.gz' -o -name '*.tar.xz' -o -name 'ompweb-omp-linux-x64' \) -print) ]] || fail 'release archive remains in the image'

docker exec --user dev "$NAME" node -e '
const fs = require("node:fs");
const [runnerTag, runnerSha256, webTag, webSha256] = process.argv.slice(1);
const info = JSON.parse(fs.readFileSync("/opt/ompweb/build-info.json", "utf8"));
if (info.runnerTag !== runnerTag || info.runnerSha256 !== runnerSha256 || info.webTag !== webTag || info.webSha256 !== webSha256) process.exit(1);
if (!info.runner || !info.web || info.runner.protocol !== 1) process.exit(1);
' "$OMPWEB_RUNNER_TAG" "$OMPWEB_RUNNER_SHA256" "$OMPWEB_WEB_TAG" "$OMPWEB_WEB_SHA256"

docker run --rm --network none --user dev \
  -e HOME=/home/dev -e XDG_DATA_HOME=/home/dev/.local/share \
  --entrypoint /opt/ompweb/ompweb-omp "$IMAGE" --runner-info > "$TMP/runner-info.json"
grep -Eq '"protocol"[[:space:]]*:[[:space:]]*1' "$TMP/runner-info.json"
grep -Fq '19.8.4-int.' "$TMP/runner-info.json"
docker run --rm --network none --user dev \
  -e HOME=/home/dev -e XDG_DATA_HOME=/home/dev/.local/share \
  --entrypoint /opt/ompweb/ompweb-omp "$IMAGE" --smoke-test
docker run --rm --network none --user dev \
  -e HOME=/home/dev -e PI_CODING_AGENT_DIR=/home/dev/.omp/agent \
  -e OMP_WEB_OMP_BIN=/opt/ompweb/ompweb-omp -e OMP_WEB_DISABLE_AUTOUPDATE=1 \
  --entrypoint /opt/ompweb/ompweb "$IMAGE" preflight | tee "$TMP/preflight.log"
grep -Fq 'preflight ok:' "$TMP/preflight.log"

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
  fail 'password SSH unexpectedly succeeded'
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
echo 'PASS: verified offline ompweb/runner, Node.js, stock omp recovery, SSH, ttyd, reports, supervision and graceful shutdown'

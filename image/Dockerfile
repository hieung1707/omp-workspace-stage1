FROM debian:bookworm-slim

ARG OMP_VERSION=19.8.4
ARG OMP_INSTALLER_SHA256=596a28c19ad95d4d52d96e31ccf69681df9b1895ec37d95d78c6076f72beb9c2
ARG S6_OVERLAY_VERSION=3.2.1.0
ARG KUBECTL_VERSION=v1.37.2
ARG TTYD_VERSION=1.7.7
ARG TARGETARCH
ARG OMPWEB_RUNNER_TAG
ARG OMPWEB_RUNNER_SHA256
ARG OMPWEB_WEB_TAG
ARG OMPWEB_WEB_SHA256

SHELL ["/bin/bash", "-o", "pipefail", "-c"]
RUN set -euo pipefail; \
    [[ $TARGETARCH == amd64 ]] || { echo 'ompweb releases require linux/amd64' >&2; exit 1; }; \
    [[ $OMPWEB_RUNNER_TAG =~ ^v19\.8\.4-int\.[0-9]{12}\.g[0-9a-f]{7}$ ]] || { echo 'OMPWEB_RUNNER_TAG must be an immutable runner release tag' >&2; exit 1; }; \
    [[ $OMPWEB_WEB_TAG =~ ^web-v0\.8\.0-int\.[0-9]{12}\.g[0-9a-f]{7}$ ]] || { echo 'OMPWEB_WEB_TAG must be an immutable ompweb release tag' >&2; exit 1; }; \
    [[ $OMPWEB_RUNNER_SHA256 =~ ^[0-9a-f]{64}$ ]] || { echo 'OMPWEB_RUNNER_SHA256 must be a lowercase SHA-256 digest' >&2; exit 1; }; \
    [[ $OMPWEB_WEB_SHA256 =~ ^[0-9a-f]{64}$ ]] || { echo 'OMPWEB_WEB_SHA256 must be a lowercase SHA-256 digest' >&2; exit 1; }

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates curl git openssh-server tmux nginx \
    procps netcat-openbsd xz-utils openssl && \
    rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    case "$TARGETARCH" in amd64) s6arch=x86_64; kubearch=amd64 ;; arm64) s6arch=aarch64; kubearch=arm64 ;; *) echo "unsupported arch: $TARGETARCH"; exit 1 ;; esac; \
    ttydarch="$s6arch"; \
    base="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    curl -fsSL "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/ttyd.${ttydarch}" -o /usr/local/bin/ttyd; \
    curl -fsSL "https://github.com/tsl0922/ttyd/releases/download/${TTYD_VERSION}/SHA256SUMS" -o /tmp/ttyd-sha256; \
    grep "ttyd.${ttydarch}$" /tmp/ttyd-sha256 | sed "s#ttyd.${ttydarch}#/usr/local/bin/ttyd#" | sha256sum -c -; \
    chmod 0755 /usr/local/bin/ttyd; \
    curl -fsSL "$base/s6-overlay-noarch.tar.xz" -o /tmp/s6-noarch.tar.xz; \
    curl -fsSL "$base/s6-overlay-noarch.tar.xz.sha256" -o /tmp/s6-noarch.sha256; \
    curl -fsSL "$base/s6-overlay-${s6arch}.tar.xz" -o /tmp/s6-arch.tar.xz; \
    curl -fsSL "$base/s6-overlay-${s6arch}.tar.xz.sha256" -o /tmp/s6-arch.sha256; \
    echo "$(cut -d' ' -f1 /tmp/s6-noarch.sha256)  /tmp/s6-noarch.tar.xz" | sha256sum -c -; \
    echo "$(cut -d' ' -f1 /tmp/s6-arch.sha256)  /tmp/s6-arch.tar.xz" | sha256sum -c -; \
    tar -C / -Jxpf /tmp/s6-noarch.tar.xz; \
    tar -C / -Jxpf /tmp/s6-arch.tar.xz; \
    curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${kubearch}/kubectl" -o /usr/local/bin/kubectl; \
    curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${kubearch}/kubectl.sha256" -o /tmp/kubectl.sha256; \
    echo "$(cat /tmp/kubectl.sha256)  /usr/local/bin/kubectl" | sha256sum -c -; \
    chmod 0755 /usr/local/bin/kubectl; \
    rm -f /tmp/s6-*.tar.xz /tmp/s6-*.sha256 /tmp/kubectl.sha256 /tmp/ttyd-sha256

RUN curl -fsSL https://omp.sh/install -o /tmp/omp-install && \
    echo "${OMP_INSTALLER_SHA256}  /tmp/omp-install" | sha256sum -c - && \
    PI_INSTALL_DIR=/usr/local/bin sh /tmp/omp-install --binary --ref "v${OMP_VERSION}" && \
    test "$(omp --version)" != "" && \
    rm -f /tmp/omp-install

RUN set -euo pipefail; \
    node_archive=node-v24.13.0-linux-x64.tar.xz; \
    curl -fsSL "https://nodejs.org/dist/v24.13.0/${node_archive}" -o "/tmp/${node_archive}"; \
    echo "e798599612f4bb71333a3397ab0d095fd62214e115aea45aa858a145fc72d67e  /tmp/${node_archive}" | sha256sum -c -; \
    tar -C /tmp -xJf "/tmp/${node_archive}"; \
    install -m 0755 /tmp/node-v24.13.0-linux-x64/bin/node /usr/local/bin/node; \
    rm -rf "/tmp/${node_archive}" /tmp/node-v24.13.0-linux-x64

RUN set -euo pipefail; \
    runner_base="https://github.com/hieung1707/oh-my-pi-ompweb/releases/download/${OMPWEB_RUNNER_TAG}"; \
    web_base="https://github.com/hieung1707/ompweb/releases/download/${OMPWEB_WEB_TAG}"; \
    curl -fsSL "${runner_base}/ompweb-omp-linux-x64" -o /tmp/ompweb-omp-linux-x64; \
    curl -fsSL "${runner_base}/ompweb-omp.sha256" -o /tmp/ompweb-omp.sha256; \
    curl -fsSL "${runner_base}/ompweb-omp.json" -o /tmp/ompweb-omp.json; \
    curl -fsSL "${web_base}/ompweb-linux-x64.tar.gz" -o /tmp/ompweb-linux-x64.tar.gz; \
    curl -fsSL "${web_base}/ompweb-linux-x64.tar.gz.sha256" -o /tmp/ompweb-linux-x64.tar.gz.sha256; \
    curl -fsSL "${web_base}/ompweb-build.json" -o /tmp/ompweb-build.json; \
    echo "${OMPWEB_RUNNER_SHA256}  ompweb-omp-linux-x64" | cmp -s - /tmp/ompweb-omp.sha256; \
    echo "${OMPWEB_WEB_SHA256}  ompweb-linux-x64.tar.gz" | cmp -s - /tmp/ompweb-linux-x64.tar.gz.sha256; \
    echo "${OMPWEB_RUNNER_SHA256}  /tmp/ompweb-omp-linux-x64" | sha256sum -c -; \
    echo "${OMPWEB_WEB_SHA256}  /tmp/ompweb-linux-x64.tar.gz" | sha256sum -c -; \
    tar -C /tmp -xzf /tmp/ompweb-linux-x64.tar.gz; \
    mv /tmp/ompweb-linux-x64 /opt/ompweb; \
    install -m 0755 /tmp/ompweb-omp-linux-x64 /opt/ompweb/ompweb-omp; \
    chmod 0755 /opt/ompweb/ompweb; \
    node -e 'const fs = require("node:fs"); const [runnerTag, runnerSha256, webTag, webSha256] = process.argv.slice(1); const read = path => JSON.parse(fs.readFileSync(path, "utf8")); fs.writeFileSync("/opt/ompweb/build-info.json", JSON.stringify({ runnerTag, runnerSha256, webTag, webSha256, runner: read("/tmp/ompweb-omp.json"), web: read("/tmp/ompweb-build.json") }, null, 2) + "\n");' \
      "$OMPWEB_RUNNER_TAG" "$OMPWEB_RUNNER_SHA256" "$OMPWEB_WEB_TAG" "$OMPWEB_WEB_SHA256"; \
    chmod 0644 /opt/ompweb/build-info.json; \
    rm -f /tmp/ompweb-omp-linux-x64 /tmp/ompweb-omp.sha256 /tmp/ompweb-omp.json \
      /tmp/ompweb-linux-x64.tar.gz /tmp/ompweb-linux-x64.tar.gz.sha256 /tmp/ompweb-build.json

RUN useradd --create-home --uid 1000 --shell /bin/bash dev && \
    usermod --password '*' dev && \
    mkdir -p /workspace /reports /run/sshd /etc/ssh/host-keys && \
    chown dev:dev /workspace /reports /home/dev

COPY entrypoint.sh /usr/local/bin/workspace-entrypoint
COPY sshd_config /etc/ssh/sshd_config
COPY nginx-reports.conf /etc/nginx/nginx-reports.conf
COPY s6-rc.d/ /etc/s6-overlay/s6-rc.d/

RUN chmod 0755 /usr/local/bin/workspace-entrypoint && \
    chmod 0755 /etc/s6-overlay/s6-rc.d/*/run && \
    touch /etc/s6-overlay/s6-rc.d/user/contents.d/sshd \
          /etc/s6-overlay/s6-rc.d/user/contents.d/ttyd \
          /etc/s6-overlay/s6-rc.d/user/contents.d/reports

EXPOSE 22 7681 8080
ENTRYPOINT ["/usr/local/bin/workspace-entrypoint"]

# ubuntu 26.04
FROM ubuntu@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      apt=3.2.1ubuntu0.1 \
      libapt-pkg7.0=3.2.1ubuntu0.1 \
      curl=8.18.0-1ubuntu2.8 \
      ca-certificates=20261130ubuntu0.26.04.1 \
      gpg=2.4.8-4ubuntu3.1 \
      dirmngr=2.4.8-4ubuntu3.1 \
      git=1:2.53.0-1ubuntu1.2 \
      unzip=6.0-29ubuntu1 \
      zip=3.0-15ubuntu3.1 \
      wget=1.25.0-2ubuntu4.4 \
      jq=1.8.1-4ubuntu2.1 \
      tar=1.35+dfsg-4ubuntu0.4 \
      sudo=1.9.17p2-1ubuntu3.2 \
      software-properties-common=0.120.2 \
      openssh-client=1:10.2p1-2ubuntu3.8 \
      pkg-config=2.5.1-4 \
      libssl-dev=3.5.5-1ubuntu3.8 \
      gcc=4:15.2.0-5ubuntu1 \
      g++=4:15.2.0-5ubuntu1 \
      make=4.4.1-3 \
      build-essential=12.12ubuntu2.26.04.2 \
    && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Docker CLI + buildx, for workflows that build container images.
#
# The runner talks to the host's Docker daemon through the socket mounted in
# docker-compose.yml (docker-outside-of-docker); no daemon runs in here. The CLI
# version is pinned to the host daemon's (29.10.1) so client and server cannot
# drift apart.
#
# Installed from Docker's official apt repository rather than the static tarball
# because the repository is GPG-signed, whereas download.docker.com publishes no
# checksum for the static binaries. The key is verified by fingerprint before
# use, and both packages are version-pinned like every other package above.
ARG DOCKER_CLI_VERSION=5:29.10.1-1~ubuntu.26.04~resolute
ARG DOCKER_BUILDX_VERSION=0.39.1-1~ubuntu.26.04~resolute
ARG DOCKER_GPG_FINGERPRINT=9DC858229FC7DD38854AE2D88D81803C0EBFCD88

RUN set -eux && \
    install -m 0755 -d /etc/apt/keyrings && \
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /tmp/docker.asc && \
    FPR="$(gpg --show-keys --with-colons --with-fingerprint /tmp/docker.asc \
      | awk -F: '/^fpr:/ {print $10; exit}')" && \
    if [ "${FPR}" != "${DOCKER_GPG_FINGERPRINT}" ]; then \
      echo "docker gpg fingerprint mismatch: got ${FPR}" >&2; exit 1; \
    fi && \
    gpg --dearmor -o /etc/apt/keyrings/docker.gpg < /tmp/docker.asc && \
    chmod a+r /etc/apt/keyrings/docker.gpg && \
    rm -f /tmp/docker.asc && \
    . /etc/os-release && \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
      > /etc/apt/sources.list.d/docker.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
      docker-ce-cli="${DOCKER_CLI_VERSION}" \
      docker-buildx-plugin="${DOCKER_BUILDX_VERSION}" && \
    rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* && \
    docker --version && docker buildx version

ARG RUNNER_VERSION=2.339.0

# Fixed UID/GID so USER can be numeric (resolvable without /etc/passwd).
RUN groupadd -g 1001 runner && useradd -m -u 1001 -g 1001 runner
WORKDIR /home/runner/actions-runner

RUN set -eux && \
    case "$(uname -m)" in \
      x86_64)  RUNNER_ARCH=x64 ;; \
      aarch64) RUNNER_ARCH=arm64 ;; \
      *)       echo "Unsupported arch: $(uname -m)"; exit 1 ;; \
    esac && \
    RUNNER_FILE="actions-runner-linux-${RUNNER_ARCH}-${RUNNER_VERSION}.tar.gz" && \
    curl -fsSL -o "${RUNNER_FILE}" \
      "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/${RUNNER_FILE}" && \
    EXPECTED_SHA=$(curl -fsSL \
      "https://api.github.com/repos/actions/runner/releases/tags/v${RUNNER_VERSION}" \
      | jq -r '.body' \
      | grep "${RUNNER_FILE}" \
      | grep -oE '[a-f0-9]{64}' \
      | head -1) && \
    test -n "${EXPECTED_SHA}" && \
    echo "${EXPECTED_SHA}  ${RUNNER_FILE}" | sha256sum -c && \
    tar xzf "${RUNNER_FILE}" && \
    rm "${RUNNER_FILE}" && \
    bash ./bin/installdependencies.sh && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* && \
    chown -R runner:runner /home/runner

COPY --chown=runner:runner entrypoint.sh .

USER 1001:1001

ENTRYPOINT ["./entrypoint.sh"]

# Prebaked sandbox image for the sbx-pi kit.
#
# Built and pushed by .github/workflows/image.yml; Renovate bumps the base
# image tag/digest (see renovate.json). Everything is intentionally installed
# UNPINNED: updates flow in via base-image bumps + scheduled rebuilds, and CI
# (Trivy scan + stub-model smoke test) gates every push, so a breaking upstream
# release never becomes the image that new sandboxes pull.
FROM fedora:latest

# Docker CE CLI + plugins — the sandbox runtime mounts the VM's docker socket,
# so Testcontainers/dev services reach it via /var/run/docker.sock.
# (repo files are fetched directly: dnf5's config-manager has no --add-repo)
RUN curl -sL -o /etc/yum.repos.d/docker-ce.repo https://download.docker.com/linux/fedora/docker-ce.repo \
 && dnf install -y docker-ce-cli docker-compose-plugin docker-buildx-plugin \
 && dnf clean all

# GitHub CLI (gh)
RUN curl -sL -o /etc/yum.repos.d/gh-cli.repo https://cli.github.com/packages/rpm/gh-cli.repo \
 && dnf install -y gh \
 && dnf clean all

# Base toolchain: node/npm (runs pi), git, java 25 JDK + maven, and the usual CLI tools
# ripgrep/fd/etc. are installed explicitly: tools like quarkus dev and pi
# download these binaries from github at runtime when they're missing, and the
# sandbox proxy cannot reach github release assets.
# Official Node.js build instead of Fedora's nodejs packages: the distro build
# (node 22/24) segfaults in pi's TUI on the sandbox VM kernel (V8 JIT crash on
# streamed LLM responses — reproduced with sig=11). The nodejs.org binary runs
# clean. Matches the host's node major.
ARG TARGETARCH
ARG NODE_VERSION=v24.22.3
# nodejs.org calls x86_64 "x64"; Docker's TARGETARCH is "amd64"
RUN NODE_ARCH=$(echo "$TARGETARCH" | sed 's/^amd64$/x64/') \
 && curl -sL -o /tmp/node.tar.gz \
      "https://nodejs.org/dist/${NODE_VERSION}/node-${NODE_VERSION}-linux-${NODE_ARCH}.tar.gz" \
 && tar -xzf /tmp/node.tar.gz -C /usr/local --strip-components=1 \
 && rm /tmp/node.tar.gz \
 && node --version

RUN dnf install -y --setopt=install_weak_deps=False \
      git jq socat tini sudo python3 curl unzip ca-certificates \
      openssh-clients fd-find ripgrep less lsof psmisc rsync bubblewrap bind-utils \
      procps-ng iproute iputils findutils tar gzip xz \
      gcc-c++ make \
      java-25-openjdk-headless java-25-openjdk-devel maven \
 && dnf clean all

# jbang (latest release from Maven Central) with an exec-handoff launcher:
# jbang.jar exits 255 with the real java command on stdout, which must be
# eval-exec'd so the child's stdout stays clean (required for MCP-over-stdio).
RUN JBANG_VERSION="$(curl -s https://repo1.maven.org/maven2/dev/jbang/jbang.bin/maven-metadata.xml \
        | sed -n 's:.*<latest>\(.*\)</latest>.*:\1:p')" \
 && mkdir -p /opt/jbang/bin \
 && curl -sL "https://repo1.maven.org/maven2/dev/jbang/jbang.bin/${JBANG_VERSION}/jbang.bin-${JBANG_VERSION}-all.jar" \
        -o /opt/jbang/bin/jbang.jar \
 && printf '%s\n' \
      '#!/usr/bin/env bash' \
      'export JBANG_RUNTIME_SHELL=bash' \
      'if [ -t 0 ]; then export JBANG_STDIN_NOTTY=false; else export JBANG_STDIN_NOTTY=true; fi' \
      'out=$(CLICOLOR_FORCE=1 java -jar /opt/jbang/bin/jbang.jar "$@")' \
      'err=$?' \
      'if [ $err -eq 255 ]; then eval exec "$out"; elif [ -n "$out" ]; then echo "$out"; exit $err; else exit $err; fi' \
      > /usr/local/bin/jbang \
 && chmod +x /usr/local/bin/jbang

# pi coding agent (unpinned on purpose — see header comment).
# typescript is baked too, so the sandbox has a working tsc for typechecks
# (pure JS, no native bindings — immune to darwin-tainted node_modules;
# see files/home/.pi/agent/APPEND_SYSTEM.md).
RUN npm install --global @earendil-works/pi-coding-agent typescript

# agent user with passwordless sudo and docker group access
RUN useradd -m -u 1000 -s /bin/bash agent \
 && usermod -aG wheel agent \
 && echo 'agent ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/agent \
 && mkdir -p /home/agent/.pi/agent \
 && chown -R agent:agent /home/agent/.pi

# pi's settings.json is baked into the IMAGE (not seeded via the kit's
# files/), so variant images can layer additional `pi install` refs on top:
# `pi install` rewrites this file inside the variant layer.
COPY --chown=agent:agent docker-settings.json /home/agent/.pi/agent/settings.json

USER agent
WORKDIR /home/agent

# Default packages (tdder skills + requesty discovery). Workspaces extend
# this via their own apm.toml — scripts/sbx-pi builds a content-hashed
# variant image (sbx-pi:local-<hash>) with those refs baked in.
# UNPINNED: the sandbox runs pi with PI_OFFLINE=1 (see spec.yaml), so startup
# uses exactly the baked copies; freshness comes from rebuilding the image.
RUN pi install git:github.com/t1/tdder \
 && pi install npm:pi-requesty-discover


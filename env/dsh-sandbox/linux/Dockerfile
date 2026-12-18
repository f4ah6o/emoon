# syntax=docker/dockerfile:1.7
# Lightweight Intel Linux (linux/amd64) isolated verification runtime for
# DeepSeek Harness Desktop (dsh) on emoon.
#
# Design goals:
# - Minimal runtime-only footprint (no compilers, Chromium, or npm/Playwright).
# - GLIBC >= 2.38 / GLIBCXX >= 3.4.32 (ubuntu:24.04) matching emoon's Linux binary.
# - Runs non-root with read-only rootfs + RAM-backed tmpfs + --network none.

FROM --platform=linux/amd64 node:24-slim AS node-bin

FROM --platform=linux/amd64 ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    coreutils \
    fonts-dejavu-core \
    libfontconfig1 \
    libssl3t64 \
    libstdc++6 \
    libx11-6 \
    libxau6 \
    libxcb1 \
    libxdmcp6 \
    libzstd1 \
    procps \
    x11-apps \
    xauth \
    xdotool \
    xvfb \
  && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Copy only the standalone node binary (skip npm/corepack to stay minimal)
COPY --from=node-bin /usr/local/bin/node /usr/local/bin/node

RUN useradd --uid 10001 --create-home --shell /bin/bash sandbox \
  && mkdir -p /opt/dsh-sandbox /ro/bin /ro/dsh /home/sandbox \
  && chown -R sandbox:sandbox /home/sandbox

COPY dummy-proxy.mjs /opt/dsh-sandbox/dummy-proxy.mjs
COPY smoke-check.mjs /opt/dsh-sandbox/smoke-check.mjs
COPY linux/entrypoint.sh /opt/dsh-sandbox/entrypoint.sh
RUN chmod 0755 /opt/dsh-sandbox/dummy-proxy.mjs /opt/dsh-sandbox/smoke-check.mjs /opt/dsh-sandbox/entrypoint.sh

USER 10001:10001
WORKDIR /home/sandbox

ENTRYPOINT ["/opt/dsh-sandbox/entrypoint.sh"]
CMD ["smoke"]

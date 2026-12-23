# All pins in this file are changed by scripts/update.sh; a weekly workflow runs it and opens a pull request
# Node and npm with current security fixes, which upstream picks up late
FROM docker.io/library/node:24.24.0-bookworm-slim@sha256:57701ab7c5e907b8a28c043c4ae5dad66156fc2016bc05602f07d688cf2c0202 AS node

FROM ghcr.io/ganesh35/claude-in-container@sha256:6e8f3a14a099383c97cb489fac19a4ad3a56c199fbfbbb973f52576c8c668e53

# The release URL names a commit, so it never moves. Version, commit and sha256 come from
# https://blob.superlogical.com/api/releases/rex/stable and must be updated together
ARG REX_VERSION=1.0.1
ARG REX_COMMIT=fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0
ARG REX_SHA256=5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac
# Renders Markdown for peek. The sha256 is the GitHub release asset's digest
ARG GLOW_VERSION=3.1.0
ARG GLOW_SHA256=cd7d25a9dda31e658b543b22628838f84fb4752d531ddbef882c3ef8133096d7

# Upstream's scheduler for routines, newer for the same reason. The sha256 is the GitHub release asset's digest
ARG SUPERCRONIC_VERSION=0.2.52
ARG SUPERCRONIC_SHA256=e618162b8c48b42027460defcfebf68349011c99c65e263a9965623a035be48f

USER 0:0
# Debian's fixes as of the build. Then Node, npm and supercronic, failing if that would replace a newer version
RUN --mount=type=bind,from=node,source=/usr/local,target=/node set -e; \
    newer() { [ "$(printf '%s\n' "$2" "$3" | sort -V | tail -n 1)" = "$3" ] || { echo "$1: upstream has $2, newer than our $3" >&2; exit 1; }; }; \
    newer node "$(node --version)" "$(/node/bin/node --version)"; \
    newer supercronic "$(supercronic -version 2>&1)" "v${SUPERCRONIC_VERSION}"; \
    apt-get update; DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends; rm -rf /var/lib/apt/lists/*; \
    rm -rf /usr/local/lib/node_modules/npm; \
    cp -a /node/lib/node_modules/npm /usr/local/lib/node_modules/npm; \
    cp -a /node/bin/node /usr/local/bin/node; \
    curl -fsSL --proto '=https' --proto-redir '=https' -o /usr/local/bin/supercronic \
      "https://github.com/aptible/supercronic/releases/download/v${SUPERCRONIC_VERSION}/supercronic-linux-amd64"; \
    echo "${SUPERCRONIC_SHA256}  /usr/local/bin/supercronic" | sha256sum -c -; \
    chmod 755 /usr/local/bin/supercronic; \
    supercronic -version; npm --version
# --no-same-owner: the binary must belong to root, so nothing in the container can replace it.
# The claude user names UID 99, which Debian lacks: ssh and git-over-ssh refuse to run without a passwd entry
RUN curl -fsSL --proto '=https' --proto-redir '=https' -o /tmp/rex.tar.gz \
      "https://blob.superlogical.com/download/rex/stable/${REX_COMMIT}/rex-linux-amd64.tar.gz" \
    && echo "${REX_SHA256}  /tmp/rex.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/rex.tar.gz -C /usr/local/bin --no-same-owner rex \
    && chmod 755 /usr/local/bin/rex && rm /tmp/rex.tar.gz \
    && rex version | grep -Fx "rex ${REX_VERSION}" \
    && curl -fsSL --proto '=https' --proto-redir '=https' -o /tmp/glow.tar.gz \
      "https://github.com/charmbracelet/glow/releases/download/v${GLOW_VERSION}/glow_${GLOW_VERSION}_Linux_x86_64.tar.gz" \
    && echo "${GLOW_SHA256}  /tmp/glow.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/glow.tar.gz -C /usr/local/bin --no-same-owner --strip-components 1 "glow_${GLOW_VERSION}_Linux_x86_64/glow" \
    && chmod 755 /usr/local/bin/glow && rm /tmp/glow.tar.gz \
    && glow --version | grep -F "glow version ${GLOW_VERSION} " \
    && useradd --uid 99 --gid 100 --home-dir /data/.home --no-create-home --shell /bin/bash claude
# ~/bin comes first, for your own commands: upstream reinstalls the tools in ~/.local/bin at start and would overwrite them.
# Rex terminals start login shells, and Debian's /etc/profile replaces the image's PATH, so set it there too
ENV PATH=/data/.home/bin:$PATH
RUN echo 'PATH=/data/.home/bin:/data/.home/.local/bin:$PATH' > /etc/profile.d/claude-rex.sh && chmod 644 /etc/profile.d/claude-rex.sh
COPY --chmod=755 entrypoint-wrapper.sh /usr/local/bin/entrypoint-wrapper.sh
COPY --chmod=755 peek /usr/local/bin/peek
COPY --chmod=644 peek-glow.yml /usr/local/share/peek/glow.yml
USER 1000:1000

LABEL org.opencontainers.image.source="https://github.com/zttimmerman/claude-rex-container" \
      org.opencontainers.image.description="claude-in-container plus a Rex server on your tailnet"

# Upstream's ENTRYPOINT (tini -g) and HEALTHCHECK are inherited; the wrapper ends by exec'ing upstream's CMD
CMD ["/usr/local/bin/entrypoint-wrapper.sh"]

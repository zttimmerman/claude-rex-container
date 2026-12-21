# Upstream, pinned by digest. scripts/update.sh changes it and the Rex pins below; a weekly workflow runs that
FROM ghcr.io/ganesh35/claude-in-container@sha256:6e8f3a14a099383c97cb489fac19a4ad3a56c199fbfbbb973f52576c8c668e53

# The release URL names a commit, so it never moves. Version, commit and sha256 come from
# https://blob.superlogical.com/api/releases/rex/stable and must be updated together
ARG REX_VERSION=1.0.1
ARG REX_COMMIT=fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0
ARG REX_SHA256=5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac

USER 0:0
# --no-same-owner: the binary must belong to root, so nothing in the container can replace it.
# The claude user names UID 99, which Debian lacks: ssh and git-over-ssh refuse to run without a passwd entry
RUN curl -fsSL --proto '=https' --proto-redir '=https' -o /tmp/rex.tar.gz \
      "https://blob.superlogical.com/download/rex/stable/${REX_COMMIT}/rex-linux-amd64.tar.gz" \
    && echo "${REX_SHA256}  /tmp/rex.tar.gz" | sha256sum -c - \
    && tar -xzf /tmp/rex.tar.gz -C /usr/local/bin --no-same-owner rex \
    && chmod 755 /usr/local/bin/rex && rm /tmp/rex.tar.gz \
    && rex version | grep -Fx "rex ${REX_VERSION}" \
    && useradd --uid 99 --gid 100 --home-dir /data/.home --no-create-home --shell /bin/bash claude
# Rex terminals start login shells, and Debian's /etc/profile replaces upstream's PATH, hiding the tools in /data
RUN echo 'PATH=/data/.home/.local/bin:$PATH' > /etc/profile.d/claude-rex.sh && chmod 644 /etc/profile.d/claude-rex.sh
COPY --chmod=755 entrypoint-wrapper.sh /usr/local/bin/entrypoint-wrapper.sh
USER 1000:1000

LABEL org.opencontainers.image.source="https://github.com/zttimmerman/claude-rex-container" \
      org.opencontainers.image.description="claude-in-container plus a Rex server on your tailnet"

# Upstream's ENTRYPOINT (tini -g) and HEALTHCHECK are inherited; the wrapper ends by exec'ing upstream's CMD
CMD ["/usr/local/bin/entrypoint-wrapper.sh"]

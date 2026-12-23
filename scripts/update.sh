#!/bin/bash
# Points the Dockerfile at the newest upstream image, stable Rex, Node 24, supercronic and glow. Usage: scripts/update.sh
# Changes nothing when both are current. Run scripts/test.sh on the result before publishing it.
set -euo pipefail
cd "$(dirname "$0")/.."
upstream=ghcr.io/ganesh35/claude-in-container

digest_of() { docker buildx imagetools inspect "$1" | awk '$1 == "Digest:" && !d {d = $2} END {print d}'; }
digest=$(digest_of "$upstream:latest")
node=$(curl -fsSL --proto '=https' --max-time 60 https://nodejs.org/dist/index.json |
  jq -r '[.[].version | select(startswith("v24."))][0] | ltrimstr("v")')
# Docker's image can trail a Node release by some days; then this fails and the next run picks it up
node_digest=$(digest_of "docker.io/library/node:$node-bookworm-slim")
glow_release=$(curl -fsSL --proto '=https' --max-time 60 ${GH_TOKEN:+-H "Authorization: Bearer $GH_TOKEN"} \
  https://api.github.com/repos/charmbracelet/glow/releases/latest)
glow=$(jq -r '.tag_name | ltrimstr("v")' <<<"$glow_release")
glow_sum=$(jq -r --arg f "glow_${glow}_Linux_x86_64.tar.gz" '.assets[] | select(.name == $f) | .digest | ltrimstr("sha256:")' <<<"$glow_release")
cron_release=$(curl -fsSL --proto '=https' --max-time 60 ${GH_TOKEN:+-H "Authorization: Bearer $GH_TOKEN"} \
  https://api.github.com/repos/aptible/supercronic/releases/latest)
cron=$(jq -r '.tag_name | ltrimstr("v")' <<<"$cron_release")
cron_sum=$(jq -r '.assets[] | select(.name == "supercronic-linux-amd64") | .digest | ltrimstr("sha256:")' <<<"$cron_release")
release=$(curl -fsSL --proto '=https' --max-time 60 https://blob.superlogical.com/api/releases/rex/stable)
version=$(jq -r .version <<<"$release")
commit=$(jq -r .commit <<<"$release")
sum=$(jq -r '.artifacts[] | select(.filename == "rex-linux-amd64.tar.gz") | .sha256' <<<"$release")

# These go into a build file, so accept only the exact shapes expected
[[ $digest =~ ^sha256:[0-9a-f]{64}$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $commit =~ ^[0-9a-f]{40}$ && $sum =~ ^[0-9a-f]{64}$ &&
  $node =~ ^24\.[0-9]+\.[0-9]+$ && $node_digest =~ ^sha256:[0-9a-f]{64}$ && $cron =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $cron_sum =~ ^[0-9a-f]{64}$ &&
  $glow =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $glow_sum =~ ^[0-9a-f]{64}$ ]] || {
  echo "unexpected release data: '$digest' '$version' '$commit' '$sum' '$node' '$node_digest' '$cron' '$cron_sum' '$glow' '$glow_sum'" >&2
  exit 1
}
sed -E -e "s|^(FROM $upstream)@.*|\1@$digest|" -e "s|^(ARG REX_VERSION=).*|\1$version|" \
  -e "s|^(ARG REX_COMMIT=).*|\1$commit|" -e "s|^(ARG REX_SHA256=).*|\1$sum|" \
  -e "s|^(FROM docker.io/library/node):.* AS node|\1:$node-bookworm-slim@$node_digest AS node|" \
  -e "s|^(ARG SUPERCRONIC_VERSION=).*|\1$cron|" -e "s|^(ARG SUPERCRONIC_SHA256=).*|\1$cron_sum|" \
  -e "s|^(ARG GLOW_VERSION=).*|\1$glow|" -e "s|^(ARG GLOW_SHA256=).*|\1$glow_sum|" Dockerfile >Dockerfile.new
if cmp -s Dockerfile Dockerfile.new; then
  rm Dockerfile.new
  echo "already current: rex $version, node $node, supercronic $cron, glow $glow, upstream $digest"
else
  mv Dockerfile.new Dockerfile
  echo "updated: rex $version, node $node, supercronic $cron, glow $glow, upstream $digest"
fi

#!/bin/bash
# Points the Dockerfile at the newest upstream image and stable Rex release. Usage: scripts/update.sh
# Changes nothing when both are current. Run scripts/test.sh on the result before publishing it.
set -euo pipefail
cd "$(dirname "$0")/.."
upstream=ghcr.io/ganesh35/claude-in-container

digest=$(docker buildx imagetools inspect "$upstream:latest" | awk '$1 == "Digest:" {print $2; exit}')
release=$(curl -fsSL --proto '=https' --max-time 60 https://blob.superlogical.com/api/releases/rex/stable)
version=$(jq -r .version <<<"$release")
commit=$(jq -r .commit <<<"$release")
sum=$(jq -r '.artifacts[] | select(.filename == "rex-linux-amd64.tar.gz") | .sha256' <<<"$release")

# These go into a build file, so accept only the exact shapes expected
[[ $digest =~ ^sha256:[0-9a-f]{64}$ && $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $commit =~ ^[0-9a-f]{40}$ && $sum =~ ^[0-9a-f]{64}$ ]] || {
  echo "unexpected release data: '$digest' '$version' '$commit' '$sum'" >&2
  exit 1
}
sed -E -e "s|^(FROM $upstream)@.*|\1@$digest|" -e "s|^(ARG REX_VERSION=).*|\1$version|" \
  -e "s|^(ARG REX_COMMIT=).*|\1$commit|" -e "s|^(ARG REX_SHA256=).*|\1$sum|" Dockerfile >Dockerfile.new
if cmp -s Dockerfile Dockerfile.new; then
  rm Dockerfile.new
  echo "already current: rex $version, upstream $digest"
else
  mv Dockerfile.new Dockerfile
  echo "updated: rex $version, upstream $digest"
fi

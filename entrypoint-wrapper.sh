#!/bin/sh
# Starts a Rex server on the tailnet, then hands over to upstream's start.sh.
# Rex problems never stop Claude: the server is restarted in the background and errors go to the container log.
set -eu
# Absolute path: /data/.home/.local/bin comes first on PATH and is writable from inside the container
rex=/usr/local/bin/rex

key=${CRC_TS_AUTHKEY:-}
keyfile=${CRC_TS_AUTHKEY_FILE:-}
host=${CRC_TS_HOSTNAME:-$(hostname)}
enabled=${CRC_REX_ENABLED:-true}
# Rex terminals inherit this environment: keep the key out of it, and drop an empty API key as start.sh does
unset CRC_TS_AUTHKEY
[ -n "${ANTHROPIC_API_KEY:-}" ] || unset ANTHROPIC_API_KEY

run_rex() {
  set -- server run --tailscale --tailscale-hostname "$host"
  # Rex needs the key only to enroll; afterwards it uses the identity saved under $HOME
  if [ -n "$key" ]; then
    printf '%s\n' "$key" | "$rex" "$@" --tailscale-auth-key-file -
  elif [ -n "$keyfile" ] && [ -r "$keyfile" ]; then
    "$rex" "$@" --tailscale-auth-key-file "$keyfile"
  else
    "$rex" "$@"
  fi
}

supervise() {
  # tini -g signals the whole process group, so Rex gets the stop signal itself; this only ends the loop
  trap 'stop=1' TERM INT
  stop=0
  while [ "$stop" = 0 ]; do
    rc=0
    run_rex || rc=$?
    [ "$stop" = 0 ] || break
    echo "rex: server exited ($rc), restarting in 10 s" >&2
    sleep 10 || true
  done
}

case $enabled in
  true)
    # start.sh reports an unwritable /data and exits, so leave that case to it
    if [ -w /data ]; then
      mkdir -p "$HOME"
      supervise &
      echo "rex: starting on the tailnet as '$host'"
    fi
    ;;
  false) echo "rex: disabled" ;;
  *)
    echo "CRC_REX_ENABLED must be true or false, got '$enabled'" >&2
    exit 1
    ;;
esac

exec /usr/local/bin/start.sh

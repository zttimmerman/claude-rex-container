#!/bin/sh
# Runs a Rex server on the tailnet next to upstream's start.sh.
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
  true) ;;
  false)
    echo "rex: disabled"
    exec /usr/local/bin/start.sh
    ;;
  *)
    echo "CRC_REX_ENABLED must be true or false, got '$enabled'" >&2
    exit 1
    ;;
esac

# start.sh reports an unwritable /data and exits, so leave that case to it
[ -w /data ] || exec /usr/local/bin/start.sh
mkdir -p "$HOME"
# Rex's Claude hook lets it reopen Claude conversations after a restart. Safe to repeat, and keeps the user's settings
timeout 30 "$rex" skill setup --agent claude </dev/null >/dev/null 2>&1 ||
  echo "rex: could not set up the Claude hook, conversations will not reopen by themselves" >&2

# Not exec: start.sh exits at once on a stop, the container would end with it, and Rex would be killed before it has
# saved its sessions. So this shell stays, and exits only after both have
stopping=0
trap 'stopping=1' TERM INT
echo "rex: starting on the tailnet as '$host'"
supervise &
rex_pid=$!
/usr/local/bin/start.sh &
main_pid=$!

# A signal interrupts wait while the process may still be running, so wait again until it is gone
rc=0
while :; do
  rc=0
  wait "$main_pid" || rc=$?
  kill -0 "$main_pid" 2>/dev/null || break
done
# On a stop, tini -g has signalled Rex already. If start.sh ended by itself, stop the rest of the process group here
if [ "$stopping" = 1 ]; then rc=0; else kill -TERM 0; fi
while kill -0 "$rex_pid" 2>/dev/null; do wait "$rex_pid" || true; done
exit "$rc"

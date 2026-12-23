#!/bin/bash
# Acceptance tests, run in parallel with the Unraid template's Extra Parameters. Usage: scripts/test.sh [image]
# Needs no Tailscale account: it stops at the sign-in link.
# shellcheck disable=SC2016 # single-quoted commands expand inside the container
set -uo pipefail
img=${1:-claude-rex-container:test}
id=crc-test-$$
work=$(mktemp -d)
# Taken from the template, so the tests cover what Unraid really runs. --restart is dropped: exits must stay visible
extra=$(sed -n 's:.*<ExtraParams>\(.*\)</ExtraParams>.*:\1:p' "$(dirname "$0")/../unraid-template.xml" | sed 's/--restart [^ ]*//')
[ -n "$extra" ] || { echo "no ExtraParams in the template" >&2; exit 1; }

cleanup() {
  for c in main key off end tools peek bad ro; do
    docker rm -f "$id-$c" >/dev/null 2>&1
    docker volume rm "$id-$c" >/dev/null 2>&1
  done
  rm -rf "$work"
}
trap cleanup EXIT

check() { if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1 (expected '$2', got '$3')"; fi; }
yes() { "$@" >/dev/null 2>&1 && echo yes || echo no; }
until_ok() { local n=$1; shift; for _ in $(seq "$n"); do "$@" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }
in_c() { docker exec "$id-$1" sh -c "$2"; }
logged() { docker logs "$id-$1" 2>&1 | grep -F "$2" >/dev/null; }
volume() { # Docker resets the owner of an empty volume, so .home must exist
  docker volume create "$id-$1" >/dev/null
  docker run --rm --platform linux/amd64 --user 0 -v "$id-$1:/data" --entrypoint sh "$img" -c "mkdir -p /data/.home && chown -R ${2:-99:100} /data"
}
start() { # case [docker args...]
  local c=$1; shift
  # shellcheck disable=SC2086 # word splitting intended
  docker run -d --platform linux/amd64 --name "$id-$c" $extra -v "$id-$c:/data" "$@" "$img" >/dev/null
}
exited() { [ "$(docker inspect -f '{{.State.Running}}' "$id-$1")" = false ]; }
healthy() { [ "$(docker inspect -f '{{.State.Health.Status}}' "$id-$1")" = healthy ]; }
rex_up() { in_c "$1" 'rex --autostart=false server status'; }
sign_in() { rex_up "$1" | grep -F https://login.tailscale.com/a/; }

t_main() {
  volume main; start main
  check "rex server answers" yes "$(yes until_ok 40 rex_up main)"
  check "tailscale reaches sign-in without capabilities" yes "$(yes until_ok 30 sign_in main)"
  check "sign-in link is in the container log" yes "$(yes until_ok 20 logged main https://login.tailscale.com/a/)"
  check "runs as claude, uid 99 gid 100" "99:100:claude" "$(in_c main 'echo $(id -u):$(id -g):$(id -un)')"
  check "no capabilities or privilege gain on any process" "" "$(in_c main 'for p in /proc/[0-9]*; do grep -HE "^(CapEff|CapPrm|CapBnd|CapAmb):.*[1-9a-f]|^NoNewPrivs:.*0" $p/status 2>/dev/null; done')"
  check "binaries and /etc are not writable" "" "$(in_c main 'for f in /etc /etc/passwd /usr/local/bin /usr/local/bin/rex /usr/local/bin/entrypoint-wrapper.sh /usr/local/bin/start.sh; do [ ! -w $f ] || echo $f; done')"
  check "nothing listens on 7297, 22 or 2222" "" "$(in_c main 'awk "\$4==\"0A\"{print \$2}" /proc/net/tcp /proc/net/tcp6 | grep -E ":(1C81|0016|08AE)$"')"
  check "claude started with Remote Control in tmux main" yes "$(yes until_ok 30 in_c main 'tmux has-session -t =main && pgrep -af "claude.* --remote-control claude-rex"')"
  check "healthcheck passes" yes "$(yes until_ok 45 healthy main)"

  in_c main 'rex new keepme --json' >/dev/null 2>&1
  check "a rex pane runs a shell as uid 99 and finds claude" yes "$(in_c main 'rex run -s keepme --wait -- sh -c "id -u; claude --version" >/data/pane 2>&1; rex run -s keepme --wait -- sh -c "{ id -u; claude --version; } >/data/pane2" >/dev/null 2>&1; grep -qx 99 /data/pane2 && grep -q "Claude Code" /data/pane2 && echo yes || cat /data/pane')"
  local before after
  before=$(in_c main 'cat ~/.local/state/rex/host-id; sha256sum ~/.local/state/rex/tsnet/node/tailscaled.state')
  docker stop -t 10 "$id-main" >/dev/null
  check "clean stop" 0 "$(docker inspect -f '{{.State.ExitCode}}' "$id-main")"
  check "rex saves and stops before the container does" yes "$(yes logged main 'Rex server stopped')"
  docker rm "$id-main" >/dev/null; start main
  until_ok 40 rex_up main
  after=$(in_c main 'cat ~/.local/state/rex/host-id')
  check "recreated container keeps the rex identity" "$(echo "$before" | head -1)" "$after"
  check "recreated container restores rex sessions" yes "$(yes until_ok 10 in_c main 'rex ls | grep keepme')"
  # Not a graceful stop: the supervisor must bring the server back
  in_c main 'pkill -KILL -f "rex server run"'
  check "a rex crash is noticed" yes "$(yes until_ok 10 logged main 'restarting in 10 s')"
  check "rex is restarted after a crash" yes "$(yes until_ok 30 rex_up main)"
}
t_key() {
  volume key; start key -e CRC_TS_AUTHKEY=tskey-auth-e2eleakcheck -e ANTHROPIC_API_KEY=
  until_ok 40 rex_up key
  check "auth key stays out of arguments and the log" "" "$(in_c key 'cat /proc/[0-9]*/cmdline | tr "\0" "\n" | grep "e2e[l]eak"'; docker logs "$id-key" 2>&1 | grep e2eleakcheck)"
  in_c key 'rex new k --json; rex run -s k --wait -- sh -c "env >/data/env"' >/dev/null 2>&1
  check "rex panes get neither the key nor an empty API key" "0 1" "$(in_c key 'grep -cE "e2eleakcheck|^ANTHROPIC_API_KEY=" /data/env; grep -c ^HOME= /data/env' | xargs)"
}
t_off() {
  volume off; start off -e CRC_REX_ENABLED=false
  check "disabled: claude still starts" yes "$(yes until_ok 40 in_c off 'pgrep -f "claude.* --remote-control"')"
  check "disabled: no rex process" no "$(yes in_c off 'pgrep -x rex')"
}
t_end() {
  volume end; start end
  until_ok 40 rex_up end
  until_ok 40 in_c end 'tmux has-session -t =main'
  in_c end 'tmux kill-server'
  check "container ends when tmux main ends, so Unraid restarts it" yes "$(yes until_ok 25 exited end)"
  check "rex stops cleanly then too" yes "$(yes logged end 'Rex server stopped')"
}
t_tools() {
  volume tools
  # An existing user's settings, and a tool like those upstream installs into /data at runtime
  docker run --rm --platform linux/amd64 --user 99:100 -v "$id-tools:/data" --entrypoint sh "$img" -c 'mkdir -p ~/.claude ~/.local/bin && echo "{\"model\":\"opus\"}" >~/.claude/settings.json && printf "#!/bin/sh\necho tool-ok\n" >~/.local/bin/e2etool && chmod +x ~/.local/bin/e2etool && mkdir ~/bin && printf "#!/bin/sh\necho mine\n" >~/bin/e2etool && chmod +x ~/bin/e2etool'
  start tools
  until_ok 40 rex_up tools
  in_c tools 'rex new t --json; rex run -s t --wait -- sh -c "e2etool >/data/run"; rex send -s t "e2etool >/data/typed; npm install -g cowsay@1.6.0 >/dev/null 2>&1; echo done >/data/npm"; rex send-key -s t enter' >/dev/null 2>&1
  check "rex run finds ~/bin before the tools in /data" yes "$(yes until_ok 10 in_c tools 'grep -x mine /data/run')"
  check "a rex shell finds ~/bin before the tools in /data" yes "$(yes until_ok 10 in_c tools 'grep -x mine /data/typed')"
  check "claude in tmux main finds ~/bin first" yes "$(yes until_ok 30 in_c tools 'p=$(pgrep -o -f "bin/claude --remote-control") && tr "\\0" "\\n" </proc/$p/environ | grep -x "PATH=/data/.home/bin:.*"')"
  until_ok 40 in_c tools 'test -f /data/npm'
  docker stop -t 10 "$id-tools" >/dev/null; docker rm "$id-tools" >/dev/null; start tools
  until_ok 40 rex_up tools
  check "tools installed from a rex shell survive recreating the container" yes "$(yes in_c tools 'cowsay hi')"
  check "claude hook is set up once, keeping the user's settings" "1 opus" "$(in_c tools 'grep -c "session-start --agent claude" ~/.claude/settings.json; node -p "require(\"/data/.home/.claude/settings.json\").model"' | xargs)"
}
t_peek() {
  volume peek; start peek
  until_ok 40 rex_up peek
  check "glow and peek belong to root" "root root" "$(in_c peek 'stat -c %U /usr/local/bin/glow /usr/local/bin/peek' | xargs)"
  in_c peek 'printf "# Peek heading\n\nSome *text*.\n" >/data/doc.md; rex new p --json; rex run -s p --keep-open -- sh -c "cd /data && peek doc.md"' >/dev/null 2>&1
  check "peek shows a file in a pane beside it" yes "$(yes until_ok 15 in_c peek 'rex block ls -s p | grep -F doc.md')"
  check "peek renders Markdown" yes "$(yes until_ok 15 in_c peek 'b=$(rex block ls -s p --json | grep -o "block:[0-9a-f-]*" | sort -u | tail -n +1); for x in $b; do rex block capture -s p -b $x; done | grep -E "^ *Peek heading" | grep -v "#"')"
}
t_bad() { volume bad; start bad -e CRC_REX_ENABLED=maybe; until_ok 20 exited bad; check "bad CRC_REX_ENABLED stops the container" 1 "$(docker inspect -f '{{.State.ExitCode}}' "$id-bad")"; }
t_ro() { volume ro 0:0; start ro; until_ok 20 exited ro; check "unwritable /data stops with upstream's error" yes "$(yes logged ro 'is not writable by uid 99:100')"; }

for t in main key off end tools peek bad ro; do "t_$t" >"$work/$t" 2>&1 & done
wait
cat "$work"/*
if grep -q '^FAIL' "$work"/*; then exit 1; fi
[ "$(cat "$work"/* | grep -c '^PASS')" -ge 32 ] || { echo "some checks did not run"; exit 1; }
echo "All tests passed"

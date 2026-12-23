# claude-rex-container

[claude-in-container](https://github.com/ganesh35/claude-in-container) plus a [Rex](https://superlogical.com) server,
for Unraid. Claude Code runs in a sandbox as before; Rex on your Mac connects to the same container over your tailnet.

Rex carries its own userspace Tailscale, so the container needs no capabilities, no TUN device, no SSH server and no
published port. **Never forward a port to it on your router.**

## Install on Unraid

1. Create the Data folder and give it to the container user: `mkdir -p DIR && chown -R 99:100 DIR`
2. Add the container from `unraid-template.xml` and set the Data folder. Keep the Extra Parameters as they are.
3. Open the container log, find `https://login.tailscale.com/a/...` and sign in. This is needed once.
4. Open the console, run `tmux new -A -s main`, and log in to Claude.
5. In the [Tailscale admin console](https://login.tailscale.com/admin), check that MagicDNS and HTTPS certificates are
   on, and consider disabling key expiry for this device; otherwise it has to sign in again when its key expires.

## Connect from the Mac

`docker exec claude-rex rex server status` prints the tailnet address. Then, on the Mac:

    rex hosts add claude-rex <address>
    rex -S claude-rex ls

In the Rex app, choose **Add Remote Host…** and enter the same address; `rex hosts` covers only the command line.

Rex admits only the Tailscale account that owns the device. Sessions keep running when the Mac disconnects. After a
container restart Rex reopens its sessions, and Claude resumes the same conversation in them. Other programs were
stopped. Turn on **Autostart** in Unraid's Docker tab so the container returns after a reboot.

## What persists

Everything in `/data`: projects, logins, Claude's skills, plugins and settings (`/data/.home/.claude`), and tools
installed with `npm install -g` or `uv tool install`. Put commands of your own in `/data/.home/bin`: it comes first on PATH,
and upstream reinstalls the tools in `/data/.home/.local/bin` when their versions change. Anything elsewhere is lost when the container is recreated, and
`apt` does not work, because the container has no root. System packages belong in the `Dockerfile`.

## Showing files

`peek FILE` shows a file in a Rex pane to the right of the one it runs in, without taking focus: Markdown rendered with
glow, filling the pane and rewrapping when it resizes, anything else in `less`. `q` closes it. From Claude's prompt, type `! peek docs/spec.md`.

The Remote Control session is separate: it stays in tmux `main`, which you can also open from a Rex pane.

## Settings added to upstream's

| Variable | Default | Meaning |
| --- | --- | --- |
| `CRC_REX_ENABLED` | `true` | `false` runs plain upstream. Use it on all but one container sharing a Data folder |
| `CRC_TS_HOSTNAME` | container hostname | Device name on the tailnet |
| `CRC_TS_AUTHKEY` | empty | Enrolls without the sign-in link. Use a one-time key, and clear it after the first start |
| `CRC_TS_AUTHKEY_FILE` | empty | The same, read from a file such as `/data/.home/ts-authkey`. Delete the file afterwards |

## Security

- Runs as `99:100` with `--cap-drop ALL` and `no-new-privileges`. Only `/data` is mounted. Rex and the wrapper belong to root.
- Everything in the container runs as one user, so **Claude can read the Tailscale identity** in
  `/data/.home/.local/state/rex/tsnet` and use Rex itself. Treat the container as a device on your tailnet: whatever your
  Tailscale access rules let this device reach, Claude can reach too.

## Build and update

    docker buildx build --platform linux/amd64 --load -t claude-rex-container:test .
    scripts/test.sh

The `Dockerfile` pins upstream and Node by digest, and Rex, supercronic and glow by SHA-256. Claude Code comes with upstream, so
that digest decides its version. Node, npm, supercronic and Debian's packages are updated on top of upstream, because it
picks up security fixes late.

Every Monday a workflow does two things:

- It rebuilds `main` as it is, which adds only Debian's latest fixes, and publishes that if all tests pass.
- It looks for new releases of the pinned parts, tests them, and opens a pull request. **Nothing new from upstream, Rex, Node or
  supercronic is published until that is merged.** The tests show that it works, not that it is safe, so read upstream's changes
  first. `scripts/update.sh` changes the pins by hand.

Pushes to `main` are built, tested and published to GHCR as `latest` and `upstream-<digest>-rex-<version>`. Unraid then
shows an update in the Docker tab.

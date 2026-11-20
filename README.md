<img src="assets/sandlada.svg" width="96" align="right" alt="sandlåda icon">

# sandlåda

*Sandlåda* is Swedish for "sandbox". Commands and file names use the plain spelling `sandlada`.

Isolated Docker containers for AI coding agents (Claude Code, Codex, Gemini CLI, opencode, Aider,
Copilot CLI, Cursor Agent, Amp) — **one container per project**, all traffic through a VPN.

Requires Docker (with the NVIDIA container toolkit for GPU support), `make` and bash.

```
git clone https://github.com/TxJson/Sandlada.git sandlada && cd sandlada
make setup          # create a container (or reconfigure one) — interactive
make tui            # zellij dashboard: shell · agent launcher · btop
make list           # all containers
make help           # everything else
```
`NAME=<container>` selects a container; it can be left out when only one exists.

## What you get

| | |
|---|---|
| **OS** | ubuntu 26.04, debian 13, fedora 44 or arch — chosen per container in setup |
| **Tools** | git, gh, mise (node LTS, python 3.12, uv), ripgrep, fd, bat, fzf, jq, neovim, btop, tmux, zellij, gum, starship, build tools |
| **Agents** | none by default — tick them in `make setup`; re-run setup to add/remove. Inside: `ai` menu or `sandlada-agent install/remove/update` |
| **Dashboard** | `make tui` → zellij session `sandlada` (detach `Ctrl-o d`, it keeps running). Agents launched from the menu open in their own tab, optionally in autonomous mode |
| **GPU** | optional NVIDIA passthrough (`--gpus all`) |

## Isolation

* **No host files.** Nothing from your machine is mounted. `~` (`/home/dev`) is a Docker volume private
  to the container. Move files explicitly:
  `make cp-in SRC=~/code/app` (→ `~/work/app`), `make cp-out SRC=work/app DEST=~/out`.
* No Docker socket, most Linux capabilities dropped, CPU/memory/pid limits.
  `sudo` works inside (optional; "no" sets `no-new-privileges`).
* **Firewall** (applied from a separate helper container — the container never holds `NET_ADMIN`,
  so even `sudo` inside can't change it):
  * `nolan` (default) – internet yes; LAN, your host/Windows, and cloud-metadata IPs blocked
  * `strict` – only the domains in `config/allowlist.txt` (+ DNS). `make firewall` refreshes IPs
  * `open` – no restrictions
* **Browser access**: ports are published on `127.0.0.1` only (reachable from Windows browsers via WSL
  localhost forwarding). Servers inside must listen on `0.0.0.0`. Each container gets its own non-clashing
  host ports — `make ports` lists them (e.g. `localhost:3100 → container :3000`).

## VPN & DNS

Every container can get its own [gluetun](https://github.com/qdm12/gluetun) gateway. The agent container
has no network of its own — it lives inside the gateway's network namespace, so:

* all traffic goes through the VPN; **kill switch**: if the tunnel is down there is no connectivity at all
* DNS is answered by the gateway's **local caching resolver**, which forwards to **Quad9 over DNS-over-TLS
  inside the tunnel** (no ISP/host DNS). Without a VPN, containers use Quad9 directly.
* the container's timezone is UTC and its locale neutral; VPN credentials stay in the gateway and are
  never visible to the agents
* supported in setup: Mullvad, Proton, NordVPN, Surfshark, IVPN, AirVPN, Windscribe, PIA, or any WireGuard
  `.conf`. Credentials are stored in `instances/<name>.vpn.env` (mode 600, git-ignored)
* `make vpn` shows the exit IP/location, `make vpn-logs` the gateway logs

Notes: OpenVPN-over-TCP is offered as the harder-to-detect option; true traffic obfuscation (Shadowsocks,
AmneziaWG, Proton Stealth) isn't built in. Pick an exit country where your AI providers operate, or their
APIs may refuse requests. Your agent accounts themselves still identify you to those providers.

## Login tips

* Claude Code: `claude` → open the URL it prints, paste the code back.
* Codex: use `codex login --device-auth` or an API key (its browser callback listens on the container's localhost).
* Gemini: `NO_BROWSER=true gemini` for a copy-paste login flow.
* Or let setup import your existing logins (see below).

## Profiles from this machine

`make setup` detects existing configs (`~/.claude`, `~/.claude.json`, `~/.codex`, `~/.gemini`, opencode,
Copilot, Cursor, Amp, `gh` login, `.gitconfig`), copies the ones you tick into the container, verifies the
copy, and — only if you tick them and type `delete` — removes the local originals.

## Save / replicate a container

```
make export NAME=myproj                      # → myproj-<date>.sandlada[.enc]
make import FILE=myproj-….sandlada.enc NAME=x  # on any machine with this repo cloned
```
A bundle holds the settings plus, as you choose, the home volume (files, logins, agents), a system snapshot
(everything installed with `sudo`, via `docker commit` — an exact replica) and the VPN credentials.
Bundles can be encrypted (AES-256, PBKDF2). Busy ports are remapped automatically on import.

## Lifecycle

| command | effect |
|---|---|
| `make up` / `make down` | start (VPN → container → firewall) / stop |
| `make update` | update agents and mise tools |
| `make rebuild` | rebuild the image from scratch, recreate the container, **keep** home |
| `make wipe` | **delete** everything inside and recreate it fresh with the same settings |
| `make destroy` | **delete** the container, its home and its settings |

Always start containers through `make` (they don't auto-restart) so the firewall is applied first.

## Layout

```
Makefile, sandlada        host CLI (bash)        lib/ui.sh   dependency-free terminal menus
config/allowlist.txt      strict-mode domains    instances/  per-container settings (git-ignored)
image/Dockerfile          one Dockerfile for all OSes (build/packages.sh maps package names)
assets/                   icon (SVG + PNG 32–512px)
image/rootfs/             files baked into the image: ai, sandlada-agent, firewall.sh, zellij & mise config
```

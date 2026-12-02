<img src="assets/sand-128.png" width="96" align="right" alt="sand icon">

# sand

Isolated Docker containers for AI coding agents (Claude Code, Codex, Gemini CLI, opencode, Aider,
Copilot CLI, Cursor Agent, Amp): **one container per project**, optionally with all traffic through a VPN.
Released as **sand-cli**; the command is `sand`.

## Install

sand needs **Docker**: Docker Engine on Linux, Docker Desktop or OrbStack on macOS, Docker Desktop
with WSL integration on Windows. The Linux packages install Docker for you as a dependency.
Every release is GPG-signed, and the installers check the signature before installing anything.

**Linux, any distro (installs for your user, no root):**
```sh
curl -fsSL https://github.com/TxJson/sand-cli/releases/latest/download/install.sh | bash
```

**Fedora / RHEL / Rocky / Alma:**
```sh
sudo rpm --import https://github.com/TxJson/sand-cli/releases/latest/download/sand-release.asc
sudo dnf install https://github.com/TxJson/sand-cli/releases/latest/download/sand-cli-<version>-1.noarch.rpm
```

**Ubuntu / Debian:** download `sand-cli_<version>_all.deb` from the
[latest release](https://github.com/TxJson/sand-cli/releases/latest), then `sudo apt install ./sand-cli_<version>_all.deb`.

**Arch Linux:** download `sand-cli-<version>-1-any.pkg.tar.zst` (and its `.sig`) from the latest release,
trust the release key once (`sudo pacman-key --add sand-release.asc && sudo pacman-key --lsign-key <fingerprint>`),
then `sudo pacman -U sand-cli-<version>-1-any.pkg.tar.zst`.

**macOS (Homebrew):**
```sh
brew tap TxJson/sand-cli https://github.com/TxJson/sand-cli
brew install sand-cli
```

**Windows (PowerShell):** sand runs inside WSL2.
1. In an **administrator** PowerShell: `wsl --install`, then restart.
2. Install Docker Desktop and turn on *Settings → Resources → WSL integration* for your distro.
3. In a normal PowerShell window:
   ```powershell
   irm https://github.com/TxJson/sand-cli/releases/latest/download/install.ps1 | iex
   ```
4. Open a new terminal. `sand` works from PowerShell, cmd and inside WSL.

Each release page has the exact commands for that version, and how to verify downloads by hand.
Until the first release exists, `install.sh` installs the development version from `main` (unsigned).

**Update:** `sand self-update` (or `brew upgrade sand-cli`).
**Uninstall:** `bash ~/.local/share/sand-cli/install.sh --uninstall` for the one-line install, your
package manager for packages, or `install.ps1 -Uninstall` on Windows. Containers and `~/.config/sand` are kept.

## Quick start

```
sand setup          # create a container (or reconfigure one), interactive
sand tui            # zellij dashboard: shell · agent launcher · btop
sand list           # all containers
sand help           # everything else
```
`-n <container>` selects a container; it can be left out when only one exists.

**Working on sand itself:** clone the repo and run `make dev-install` (links `~/.local/bin/sand` to
the checkout), then `make` lists the development targets (tests, lint, image builds, releases).

## What you get

| | |
|---|---|
| **OS** | ubuntu 26.04, debian 13, fedora 44 or arch, chosen per container in setup |
| **Tools** | git, gh, mise (node LTS, python 3.12, uv), ripgrep, fd, bat, fzf, jq, neovim, btop, tmux, zellij, gum, starship, build tools |
| **Agents** | none by default; tick them in `make setup`; re-run setup to add/remove. Inside: `ai` menu or `sandlada-agent install/remove/update` |
| **Dashboard** | `make tui` → zellij session `sandlada` (detach `Ctrl-o d`, it keeps running). Agents launched from the menu open in their own tab, optionally in autonomous mode |
| **GPU** | optional NVIDIA passthrough (`--gpus all`) |

## Isolation

* **No host files.** Nothing from your machine is mounted. `~` (`/home/dev`) is a Docker volume private
  to the container. Move files explicitly:
  `make cp-in SRC=~/code/app` (→ `~/work/app`), `make cp-out SRC=work/app DEST=~/out`.
* No Docker socket, most Linux capabilities dropped, CPU/memory/pid limits.
  `sudo` works inside (optional; "no" sets `no-new-privileges`).
* **Firewall** (applied from a separate helper container; the container never holds `NET_ADMIN`,
  so even `sudo` inside can't change it):
  * `nolan` (default) - internet yes; LAN, your host/Windows, and cloud-metadata IPs blocked
  * `strict` - only the domains and IP ranges in `config/allowlist.txt` (+ DNS). Domains are resolved to IPs, so `make firewall` refreshes them
  * `open` - no restrictions
* **Browser access**: ports are published on `127.0.0.1` only (reachable from Windows browsers via WSL
  localhost forwarding). Servers inside must listen on `0.0.0.0`. Each container gets its own non-clashing
  host ports: `make ports` lists them (e.g. `localhost:3100 → container :3000`).

## VPN & DNS

Every container can get its own [gluetun](https://github.com/qdm12/gluetun) gateway. The agent container
has no network of its own: it lives inside the gateway's network namespace, so:

* all traffic goes through the VPN; **kill switch**: if the tunnel is down there is no connectivity at all
* DNS is answered by the gateway's **local caching resolver**, which forwards to **Quad9 over DNS-over-TLS
  inside the tunnel** (no ISP/host DNS). Without a VPN, containers use Quad9 directly.
* the container's timezone is UTC and its locale neutral; VPN credentials stay in the gateway and are
  never visible to the agents
* supported in setup: Mullvad, Proton, NordVPN, Surfshark, IVPN, AirVPN, Windscribe, PIA, or any WireGuard
  `.conf`. Credentials are stored in `instances/<name>.vpn.env` (mode 600, git-ignored)
* `make vpn` shows the exit IP/location, `make vpn-logs` the gateway logs, `make vpn-ping [HOST=x]` pings through the tunnel

Notes: OpenVPN-over-TCP is offered as the harder-to-detect option; true traffic obfuscation (Shadowsocks,
AmneziaWG, Proton Stealth) isn't built in. Pick an exit country where your AI providers operate, or their
APIs may refuse requests. Your agent accounts themselves still identify you to those providers.

## VSCodium

Tick "VSCodium" in `make setup`, then:

```
make code NAME=myproj               # opens ~/work
make code NAME=myproj DIR=work/app  # opens another folder
```

VSCodium runs on your computer; files, terminals, extensions and language servers run inside the
container over SSH (the [Open Remote - SSH](https://open-vsx.org/extension/jeanp413/open-remote-ssh)
extension, installed automatically on first use). Ports you open in VS Code's Ports view are forwarded
through the same SSH connection, so they work even if they aren't in the container's published list.

* Under WSL the Windows VSCodium is used, so setup writes to `%USERPROFILE%\.ssh` (Windows' ssh client).
  Elsewhere it uses `~/.ssh`.
* Each container gets its own key (`~/.ssh/sandlada/<name>_ed25519`) and a pinned host key, so there is
  no "trust this host?" prompt. A marked `Host sandlada-<name>` block is added at the top of your ssh
  `config` (the original is saved once as `config.sandlada-backup`); `make destroy` removes it again.
* In the container the SSH server runs as the unprivileged `dev` user: key login only, no password,
  no root, published on `127.0.0.1` only (through the VPN gateway when one is configured).
* The first connection downloads the VSCodium server from GitHub and extensions come from Open VSX;
  both are in the `strict` allowlist.

## Login tips

* Claude Code: `claude` → open the URL it prints, paste the code back.
* Codex: use `codex login --device-auth` or an API key (its browser callback listens on the container's localhost).
* Gemini: `NO_BROWSER=true gemini` for a copy-paste login flow.
* Or let setup import your existing logins (see below).

## Profiles from this machine

`make setup` detects existing configs (`~/.claude`, `~/.claude.json`, `~/.codex`, `~/.gemini`, opencode,
Copilot, Cursor, Amp, `gh` login, `.gitconfig`), copies the ones you tick into the container, verifies the
copy, and removes the local originals only if you tick them and type `delete`.

## Save / replicate a container

```
make export NAME=myproj                      # → myproj-<date>.sandlada[.enc]
make import FILE=myproj-….sandlada.enc NAME=x  # on any machine with this repo cloned
```
A bundle holds the settings plus, as you choose, the home volume (files, logins, agents), a system snapshot
(everything installed with `sudo`, via `docker commit`, so it is an exact replica) and the VPN credentials.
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
assets/                   icon (SVG + PNG 32-512px)
image/rootfs/             files baked into the image: ai, sandlada-agent, firewall.sh, zellij & mise config
```

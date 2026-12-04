<p align="center">
  <img src="assets/sand-128.png" width="112" alt="">
</p>

<h1 align="center">sand CLI</h1>

<p align="center">
  Isolated Docker containers for AI coding agents, <b>one container per project</b>,<br>
  optionally with all traffic through a VPN.
</p>

sand CLI runs Claude Code, Codex, Gemini CLI, opencode, Aider, Copilot CLI, Cursor Agent and Amp in
containers that can't see your files, your network or each other. It is released as **sand-cli**;
the command is `sand`.

## Install

sand CLI needs **Docker**: Docker Engine on Linux, Docker Desktop or OrbStack on macOS, Docker Desktop
with WSL integration on Windows. The Linux packages install Docker for you as a dependency.
Every release is GPG-signed. The one-line installers (Linux, Windows), Homebrew's checksum and `sand self-update`
check each download before installing anything. For the rpm and deb packages, run the check shown below yourself:
`dnf` and `apt` don't check a package file you give them by hand.

**Linux, any distro (installs for your user, no root):**
```sh
curl -fsSL https://github.com/TxJson/sand-cli/releases/latest/download/install.sh | bash
```

**Fedora / RHEL / Rocky / Alma:**
```sh
sudo rpm --import https://github.com/TxJson/sand-cli/releases/latest/download/sand-release.asc
curl -fsSLO https://github.com/TxJson/sand-cli/releases/latest/download/sand-cli-<version>-1.noarch.rpm
rpm -K sand-cli-<version>-1.noarch.rpm        # must say "digests signatures OK"
sudo dnf install ./sand-cli-<version>-1.noarch.rpm
```

**Ubuntu / Debian:** download `sand-cli_<version>_all.deb`, `SHA256SUMS`, `SHA256SUMS.asc` and `sand-release.asc` from the
[latest release](https://github.com/TxJson/sand-cli/releases/latest), check them, then install:
```sh
gpg --import sand-release.asc && gpg --verify SHA256SUMS.asc SHA256SUMS
sha256sum --check --ignore-missing SHA256SUMS
sudo apt install ./sand-cli_<version>_all.deb
```

**Arch Linux:** download `sand-cli-<version>-1-any.pkg.tar.zst` (and its `.sig`) from the latest release,
trust the release key once (`sudo pacman-key --add sand-release.asc && sudo pacman-key --lsign-key <fingerprint>`),
then `sudo pacman -U sand-cli-<version>-1-any.pkg.tar.zst`.

**macOS (Homebrew):**
```sh
brew tap TxJson/sand-cli https://github.com/TxJson/sand-cli
brew install sand-cli
```

**Windows (PowerShell):** sand CLI runs inside WSL2.
1. In an **administrator** PowerShell: `wsl --install`, then restart.
2. Install Docker Desktop and turn on *Settings → Resources → WSL integration* for your distro.
3. In a normal PowerShell window:
   ```powershell
   irm https://github.com/TxJson/sand-cli/releases/latest/download/install.ps1 | iex
   ```
4. Open a new terminal. `sand` works from PowerShell, cmd and inside WSL. `sand self-update` from any of
   them updates the copy inside WSL. From cmd, put arguments containing `& | ^ % < >` in double quotes
   (cmd itself reads those characters). From PowerShell, quotes don't help: PowerShell hands such an
   argument to `sand.cmd` unquoted and cmd splits it, so `sand exec -- echo "a&b"` runs `b` as a Windows
   command. Run commands with these characters in a WSL terminal instead.

Each release page has the exact commands for that version, and how to verify downloads by hand.

`sudo` is only for installing the package: run `sand` itself as your own user. On Linux that needs Docker
without sudo: `sudo usermod -aG docker $USER`, then log out and back in.
The installer never falls back to unsigned code: the development version from `main` takes `--main`
(`curl … | bash -s -- --main`), and `--git` installs a git clone instead.

**Update:** `sand self-update` (or `brew upgrade sand-cli`).
**Uninstall:** `sand uninstall` removes sand CLI the way it was installed (installer, package or Homebrew).
Your containers and settings are kept; `sand uninstall --purge` deletes those too.

## Quick start

```
sand setup          # create a container (or reconfigure one), interactive
sand tui            # zellij dashboard: shell · agent launcher · monitor
sand code           # open your editor connected to the container
sand list           # all containers
sand help           # every command
```
`-n <container>` selects a container; it can be left out when only one exists. Every command has
`--help`. Tab completion: `source <(sand completion bash)` in `~/.bashrc` (also `zsh`, `fish`: see
`sand completion --help`).

## What you get

| | |
|---|---|
| **OS** | Ubuntu, Debian, Fedora, Rocky, Alma, Arch or Alpine (experimental), with a version of your choice, or any Docker image. Chosen per container in `sand setup` |
| **Tools** | git, gh, mise (node LTS, python, uv), ripgrep, fd, bat, fzf, jq, neovim, btop, tmux, zellij, gum, starship, build tools |
| **Agents** | none by default; tick them in `sand setup`, re-run it to add or remove. Inside: the `ai` menu or `sand-agent install/remove/update` |
| **Dashboard** | `sand tui` → zellij session `sand` (detach with `Ctrl-o d`, it keeps running). Agents launched from the menu open in their own tab, optionally in autonomous mode |
| **Editors** | VS Code, VSCodium, Cursor, Zed, JetBrains or anything else that connects over SSH |
| **GPU** | optional NVIDIA passthrough (needs the NVIDIA container toolkit) |

## Isolation

* **No host files.** Nothing from your machine is mounted. `~` (`/home/dev`) is a Docker volume private
  to the container. Move files explicitly:
  `sand cp-in ~/code/app` (→ `~/work/app`), `sand cp-out work/app ~/out`.
* No Docker socket, most Linux capabilities dropped, CPU/memory/pid limits.
  `sudo` works inside (optional; "no" sets `no-new-privileges`).
* **Firewall** (applied from a separate helper container; the container never holds `NET_ADMIN`,
  so even `sudo` inside can't change it):
  * `nolan` (default): internet yes; LAN, your host/Windows, and cloud-metadata IPs blocked
  * `strict`: only the domains and IP ranges in the allowlist (+ DNS). Copy `config/allowlist.txt` to
    `~/.config/sand/allowlist.txt` to edit it. Domains are resolved to IPs, so `sand firewall` refreshes them
  * `open`: no restrictions
* **Browser access**: ports are published on `127.0.0.1` only (reachable from Windows browsers via WSL
  localhost forwarding). Servers inside must listen on `0.0.0.0`. Each container gets its own non-clashing
  host ports: `sand ports` lists them (e.g. `localhost:3100 → container :3000`).

## VPN & DNS

Every container can get its own [gluetun](https://github.com/qdm12/gluetun) gateway. The agent container
has no network of its own: it lives inside the gateway's network namespace, so:

* all traffic goes through the VPN; **kill switch**: if the tunnel is down there is no connectivity at all
* DNS is answered by the gateway's **local caching resolver**, which forwards to **Quad9 over DNS-over-TLS
  inside the tunnel** (no ISP/host DNS). Without a VPN, containers use Quad9 directly.
* the container's timezone is UTC and its locale neutral; VPN credentials stay in the gateway and are
  never visible to the agents
* supported in setup: Mullvad, Proton, NordVPN, Surfshark, IVPN, AirVPN, Windscribe, PIA, or any WireGuard
  `.conf`. Setup tests the connection before building anything.
* **Credentials are never stored in a readable file.** They go into your system keyring (GNOME Keyring /
  KWallet via libsecret, the macOS Keychain, or Windows DPAPI under WSL), or a passphrase-encrypted file
  when there is no keyring. They are written to a private runtime folder only while the gateway starts.
* `sand vpn` shows the exit IP/location, `sand vpn-logs` the gateway logs, `sand vpn-test [HOST]` checks
  ping, DNS and HTTPS through the tunnel

Notes: OpenVPN-over-TCP is offered as the harder-to-detect option; true traffic obfuscation (Shadowsocks,
AmneziaWG, Proton Stealth) isn't built in. Pick an exit country where your AI providers operate, or their
APIs may refuse requests. Your agent accounts themselves still identify you to those providers.

## Editors over SSH

Turn on "Editor access over SSH" in `sand setup`. Your editor runs on your computer; files, terminals,
extensions and language servers run inside the container.

```
sand code                    # opens ~/work in the first editor found (VSCodium, VS Code, Cursor, Zed)
sand code --editor zed       # pick one (or set SAND_EDITOR)
sand code work/app           # another folder
ssh sand-myproj              # plain SSH works too
```

Any other editor that connects over SSH (JetBrains Gateway, Neovim, Emacs TRAMP…) can use the host
`sand-<name>` directly. For VSCodium and VS Code, `sand code` installs the Remote - SSH extension on first use.

* Each container gets its own key (`~/.ssh/sand/<name>_ed25519`) and a pinned host key, so there is no
  "trust this host?" prompt. A marked `Host sand-<name>` block is added at the top of your ssh `config`
  (the original is saved once as `config.sand-backup`); `sand destroy` removes it again.
* Under WSL the entry is written to both `~/.ssh` and Windows' `%USERPROFILE%\.ssh`, so editors installed
  on either side find it.
* In the container the SSH server runs as the unprivileged `dev` user: key login only, no password, no
  root, published on `127.0.0.1` only (through the VPN gateway when one is configured).
* The first connection downloads the editor's server into the container. With the `strict` firewall,
  the allowlist has a group for each editor; delete the ones you don't use.
* Ports you open in the editor's Ports view are forwarded through the same SSH connection, so they work
  even if they aren't in the container's published list.

## Login tips

* Claude Code: `claude` → open the URL it prints, paste the code back.
* Codex: use `codex login --device-auth` or an API key (its browser callback listens on the container's localhost).
* Gemini: `NO_BROWSER=true gemini` for a copy-paste login flow.
* Or let setup import your existing logins (see below).

## Profiles from this machine

`sand setup` detects existing configs (`~/.claude`, `~/.claude.json`, `~/.codex`, `~/.gemini`, opencode,
Copilot, Cursor, Amp, `gh` login, `.gitconfig`), copies the ones you tick into the container, verifies the
copy, and removes the local originals only if you tick them and type `delete`.

## Save / replicate a container

```
sand export -n myproj                    # → myproj-<date>.sand[.enc]
sand import myproj-….sand.enc -n other   # on any computer with sand CLI installed
```
A bundle holds the settings plus, as you choose, the home volume (files, logins, agents), a system snapshot
(everything installed with `sudo`, via `docker commit`, so it is an exact replica) and the VPN credentials.
Bundles can be encrypted (AES-256, PBKDF2), and always are when they include VPN credentials. Busy ports
are remapped automatically on import. Import bundles only from people you trust: a system snapshot runs as given.

In scripts, say what to include instead of answering questions (`sand export --help`):
```
SAND_BUNDLE_PASSPHRASE=… sand export -n myproj --encrypt --no-system backup.sand
sand import backup.sand.enc -n restored --passphrase-file ~/.sand-pass
```
Without a terminal, a bundle holding the home volume (your logins) is never written unencrypted unless you
pass `--unencrypted`.

## Lifecycle

| command | effect |
|---|---|
| `sand up` / `sand down` | start (VPN → container → firewall) / stop |
| `sand update` | update agents and mise tools (a strict container is relaxed to nolan while it downloads, then made strict again) |
| `sand rebuild [--image IMG]` | rebuild the image from scratch, recreate the container, **keep** home (asks before dropping an imported system snapshot) |
| `sand wipe` | **delete** everything inside and recreate it fresh with the same settings |
| `sand destroy` | **delete** the container, its home, its settings and its VPN credentials |

Start containers with `sand up` (they don't auto-restart) so the firewall is applied first. If one was
started some other way (`docker start`, Docker Desktop), the next sand command notices the missing
firewall and applies it again. After updating sand, a container may be recreated once on its next start
when its settings changed shape; home is kept.

## Scripting and troubleshooting

* Data goes to stdout, progress and messages to stderr: `sand list --json`, `sand list -q` (names
  only) and `sand ports` can be piped. `NO_COLOR=1` turns colour off.
* Exit codes: `0` done, `1` failed, `2` wrong usage (unknown command or option). `sand exec`, `sand
  shell` and `sand tui` end with the status of what ran inside.
* Image builds show one line with the current step; the full output is in
  `~/.config/sand/logs/build-<image>.log`, and its end is shown when a build fails.
* `SAND_DEBUG=1 sand …` shows every step with its file and line, and the whole build output.
* Image builds no longer use the host's network. If downloads time out because a VPN app on this
  computer blocks container traffic, `SAND_BUILD_HOST_NETWORK=1` brings the old behaviour back.

## Developing sand CLI

Clone the repo and run `make dev-install`: it links `~/.local/bin/sand` to your checkout, so edits take
effect at once. `make` lists the development targets by category: tests, lint, image builds, releases.

```
bin/sand                  the CLI (bash 4+)            lib/            its modules (ui, vpn, secrets, setup…)
config/allowlist.txt      strict-mode allowlist        image/          Dockerfile, distro list, build scripts
install.sh                one-line installer           packaging/      rpm/deb/Arch, Homebrew, Windows
tests/                    bats, terminal UI, e2e       scripts/        lint, test, release helpers
```

Releases: bump `VERSION` (`make bump`), commit, then run the **Release** workflow in GitHub Actions.
It tests, builds and signs every installer, test-installs each one, and publishes the GitHub release.

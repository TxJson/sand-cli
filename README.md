<p align="center">
  <img src="assets/sand-128.png" width="112" alt="">
</p>

<h1 align="center">sand CLI</h1>

<p align="center">
  Sandboxed Docker containers for AI coding agents, one per project.
</p>

> [!WARNING]
> **Entirely experimental.** Sand CLI is an unfinished work in progress: expect bugs, missing
> features and breaking changes between releases. Don't rely on it as your only security boundary.

> [!NOTE]
> Sand CLI is built with the help of LLM tools. Review the code before you rely on it.

## Why

AI coding agents (Claude Code, Codex, Gemini CLI, opencode, Aider, Copilot CLI, Cursor Agent, Amp)
run commands on your machine. sand gives each project its own container so an agent:

- **can't see your files**: its home is a private Docker volume, and you copy files in and out yourself
- **can't reach your network**: a firewall blocks your LAN and host, or allows only listed domains
- **can't touch other projects**: every container is separate
- **can optionally go through a VPN**, with a kill switch

## Install

Requires **Docker** (Docker Desktop with WSL integration on Windows).

- **Linux:**
  ```sh
  curl -fsSL https://github.com/TxJson/sand-cli/releases/latest/download/install.sh | bash
  ```
- **Windows** (needs WSL2):
  ```powershell
  irm https://github.com/TxJson/sand-cli/releases/latest/download/install.ps1 | iex
  ```
- **rpm / deb / Arch:** see the [releases page](https://github.com/TxJson/sand-cli/releases/latest).

Releases are GPG-signed, and the installers check them. Update with `sand self-update`;
remove with `sand uninstall`.

## Usage

```sh
sand setup    # create a container (interactive)
sand tui      # dashboard: shell, agent launcher, monitor
sand code     # open your editor in the container over SSH
sand up       # start   ·   sand down   # stop
sand help     # all commands (each has --help)
```

- `-n <name>` picks a container (optional when there's only one).
- `sand cp-in` / `sand cp-out` copy files in and out (`~` is the container's home). Before replacing anything that exists they ask: overwrite, keep both, or skip.
- `sand rebuild` keeps your home volume; `sand wipe` and `sand destroy` delete it.

## Features

- **Distros:** Ubuntu, Debian, Fedora, Rocky, Alma, Arch, Alpine (experimental) or any Docker image
- **Tools:** git, gh, mise (node, python, uv), ripgrep, fzf, neovim, tmux, zellij
- **Firewall modes:** `nolan` (default), `strict` ([allowlist](config/allowlist.txt)) or `open`
- **Hardening:** no Docker socket, dropped capabilities, resource limits
- **VPN:** [gluetun](https://github.com/qdm12/gluetun) with Mullvad, Proton, NordVPN and others, or any
  WireGuard config; credentials are kept in your system keyring
- **Editors:** VS Code, VSCodium, Cursor, Zed, JetBrains or anything that uses SSH
- **Logins:** setup can copy your existing agent logins into the container
- **Export / import:** move a container to another machine as a bundle, optionally encrypted
- **GPU:** optional NVIDIA passthrough

## Troubleshooting

- `SAND_DEBUG=1 sand …` shows every step
- Build logs are in `~/.config/sand/logs/`
- `sand vpn-test` checks the VPN connection

## Development

- `make dev-install` links `sand` to your checkout
- `make` lists targets (test, lint, images, release)
- Code lives in `bin/sand` and `lib/` (bash 4+); the container image is in `image/`

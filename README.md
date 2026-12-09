<p align="center">
  <img src="assets/sand-128.png" width="112" alt="">
</p>

<h1 align="center">Sand CLI</h1>

<p align="center">
  Sandboxed Docker containers for AI coding agents, one per project.
</p>

> [!WARNING]
> Sand CLI is entirely experimental: expect bugs, missing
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

- **Distros:** Ubuntu, Debian, Fedora, Rocky, Alma, Arch or any Docker image ([supported systems](#supported-systems))
- **Tools:** git, gh, mise (node, python, uv), ripgrep, fzf, neovim, tmux, zellij
- **Firewall modes:** `nolan` (default), `strict` ([allowlist](config/allowlist.txt)) or `open`
- **Hardening:** no Docker socket, dropped capabilities, resource limits
- **VPN:** [gluetun](https://github.com/qdm12/gluetun) with Mullvad, Proton, NordVPN and others, or any
  WireGuard config; credentials are kept in your system keyring
- **Editors:** VS Code, VSCodium, Cursor, Zed, JetBrains or anything that uses SSH
- **Logins:** setup can copy your existing agent logins into the container
- **Export / import:** move a container to another machine as a bundle, optionally encrypted
- **GPU:** optional NVIDIA passthrough

## Supported systems

### Host: where you run sand

| System             | Install with                                  | Docker                              | Supported since | Dropped in |
|--------------------|-----------------------------------------------|-------------------------------------|-----------------|------------|
| Linux (any distro) | `install.sh`, or the deb / rpm / Arch package | Docker Engine                       | v0.1.0          |            |
| macOS              | Homebrew (see the [Formula](Formula/))        | Docker Desktop or OrbStack          | v0.1.0          |            |
| Windows (WSL2)     | `install.ps1`                                 | Docker Desktop with WSL integration | v0.1.0          |            |

sand itself is bash scripts; the container image is built for x86_64 and arm64.

### Container base images

Offered by `sand setup` and tested in CI. Any other image still works through "Other image…"
(bring your own packages).

| System      | Image versions      | Package family | Supported since | Dropped in                  |
|-------------|---------------------|----------------|-----------------|-----------------------------|
| Ubuntu      | 26.04, 24.04, 26.10 | apt            | v0.1.0          |                             |
| Debian      | trixie, bookworm    | apt            | v0.1.0          |                             |
| Fedora      | 45, 44, rawhide     | dnf            | v0.1.0          |                             |
| Rocky Linux | 10, 9               | dnf            | v0.1.0          |                             |
| AlmaLinux   | 10, 9               | dnf            | v0.1.0          |                             |
| Arch Linux  | latest              | pacman         | v0.1.0          |                             |
| Alpine      | 3.24, 3.23          | apk            | v0.1.0          | Next release (after v0.3.1) |

Alpine was dropped because Node's musl builds lag its releases: mise then compiled Node from
source, which failed. An Alpine image still works through "Other image…".

## Troubleshooting

- `SAND_DEBUG=1 sand …` shows every step
- Build logs are in `~/.config/sand/logs/`
- `sand vpn-test` checks the VPN connection

## Development

- `make dev-install` builds the Go binary and links `sand` to it; it hands every command to `bin/sand`, so bash edits take effect at once
- `make` lists targets (test, lint, images, release)
- Code lives in `bin/sand` and `lib/` (bash 4+); the container image is in `image/`
- The host CLI is moving to Go ([#8](https://github.com/TxJson/sand-cli/issues/8)): `cmd/sand` and `internal/`, needs Go 1.26+ and [golangci-lint](https://golangci-lint.run) v2
  - `make build` builds `build/sand`, `make go-check` runs vet, tests, lint and the boundary checks
  - `make test-bin` runs `tests/cli.bats` against the Go binary

## License

Apache License 2.0: see [LICENSE](LICENSE) and [NOTICE](NOTICE).

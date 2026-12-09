## v0.4.0 (unreleased)

- sand-cli is now licensed under the Apache License 2.0 (`LICENSE`, `NOTICE`). Releases before this had no license.
- Alpine is no longer offered by `sand setup` or tested: mise compiles Node from source whenever the musl build lags a release, which fails. An Alpine image now goes through "bring your own" like any other unknown distro.
- `sand shell` no longer hangs without a prompt, and `sand exec` gets a terminal when run from one: both passed `-i` instead of `-it` to `docker exec`, because the terminal check ran inside `$(...)`.
- `sand cp-in` and `cp-out` ask before touching anything the destination already has: overwrite, keep both (the new one becomes `name-1.ext`, `name-2.ext`...) or skip, with a box to do the same for all. Existing folders can be merged, kept both or skipped; identical files are left alone. Without a terminal, `--overwrite`, `--rename` or `--skip` decide, and with none of them nothing is copied.
- `sand cp-in SRC ~/work` copies to `~/work` in the container. The shell had already turned `~/work` into the host's home path, which ended up as `/home/dev/home/<you>/work`. `cp-out` reads its source the same way.
- `sand import` says "wrong passphrase" for every wrong passphrase. About 1 in 256 got past the decryption check and was reported as "Not a sand bundle" instead. Nothing was imported either way.
- sand is being rewritten in Go (#8). The first step is a Go binary that runs the existing bash version for every command, so nothing changes for you yet. It's built and tested in CI but not yet part of the release.
- For contributors: `make dev-install` now builds the Go binary and links `sand` to it, so it needs Go 1.26+. New targets: `make build`, `make go-check` (vet, tests, golangci-lint and the import boundary checks, also run by `make check`) and `make test-bin` (the CLI tests against the Go binary).

## v0.3.0 (unreleased)

- Security: importing a bundle no longer runs anything from it. Settings files are read, never sourced; imported names, ports, network modes, VPN settings and image tags are checked, a bundle's own image and VPN credentials are never taken, and archive members other than the expected files are refused.
- Security: the firewall is put back (or the container stopped) when a command fails after relaxing it, is swapped in atomically when re-applied (no open moment, and connections opened before strict are cut), and is applied again when a container was started outside sand.
- Security: the installer and self-update no longer fall back to the unsigned main branch when the release lookup fails; `install.sh --main` asks for it explicitly. The tools in the image are pinned by checksum, and the VPN gateway image by digest.
- Strict mode allows all of GitHub's published address ranges: github.com answers with a different regional address almost every lookup, so the name alone failed intermittently (seen from Azure, and likely outside the US). `scripts/update-allowlist.sh` refreshes them.
- Exports never write your logins unencrypted unless you pass `--unencrypted`. New export options: `--encrypt`, `--no-home`, `--no-system`, `--with-vpn`, `--passphrase-file` (or `SAND_BUNDLE_PASSPHRASE`).
- Copied profiles are compared file by file (sha256) before any local copy is deleted.
- Every command has `--help` and rejects unknown options and extra arguments with exit code 2. Scripts that passed extra arguments will now stop with a usage error.
- `sand exec`, `shell` and `tui` end with the status of what ran inside.
- `sand logs` is gone (the container only runs a placeholder process, so it showed nothing useful).
- `sand list --json` and `sand list -q`; columns fit their contents. Messages go to stderr, data to stdout; `NO_COLOR` is respected.
- Clear messages when Docker is missing or not running, and when a step fails (`SAND_DEBUG=1` shows every step).
- Image builds are quiet: one line shows the current step, the full output goes to `~/.config/sand/logs/`. They no longer use the host's network; `SAND_BUILD_HOST_NETWORK=1` brings that back.
- `sand update` on a strict container relaxes it to nolan while it downloads, and makes it strict again afterwards, also when the update fails.
- `sand rebuild --image IMAGE`, and a confirmation before a rebuild drops an imported system snapshot. `sand uninstall --purge` asks you to type "purge".
- Shell completion: `sand completion bash|zsh|fish`.
- `install.sh --help` works when the script is piped into bash.
- Homebrew: sand uses Homebrew's OpenSSL instead of macOS's LibreSSL. Windows: `sand.cmd` runs sand through `wsl.exe --exec`; from PowerShell, run commands whose arguments contain `& | ^ < > %` in a WSL terminal (see the README).
- A read-only `~/.ssh/config` is left alone; sand prints the block to add by hand.
- Existing containers are recreated once on their next start (a new tmpfs for the firewall state); home is kept.

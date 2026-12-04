## v0.3.0 (unreleased)

- Security: importing a bundle no longer runs anything from it. Settings files are read, never sourced; imported names, ports, network modes, VPN settings and image tags are checked, a bundle's own image and VPN credentials are never taken, and archive members other than the expected files are refused.
- Security: the firewall is put back (or the container stopped) when a command fails after relaxing it, is swapped in atomically when re-applied (no open moment, and connections opened before strict are cut), and is applied again when a container was started outside sand.
- Security: the installer and self-update no longer fall back to the unsigned main branch when the release lookup fails; `install.sh --main` asks for it explicitly. The tools in the image are pinned by checksum, and the VPN gateway image by digest.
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
- Homebrew: sand uses Homebrew's OpenSSL instead of macOS's LibreSSL. Windows: `sand.cmd` runs sand through `wsl.exe --exec`.
- A read-only `~/.ssh/config` is left alone; sand prints the block to add by hand.
- Existing containers are recreated once on their next start (a new tmpfs for the firewall state); home is kept.

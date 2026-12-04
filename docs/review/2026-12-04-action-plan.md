# sand-cli action plan

Date: 2026-12-04. Based on [the review report](2026-12-04-report.md) (finding IDs refer to it). Target: 0.2.1, commit ade155d.

Conventions: one commit per step. Releases are manual only: bump `VERSION` with `make bump`, then run the Release workflow by hand. Do not add automatic triggers to `release.yml`. Sizes: S under half a day, M about a day, L several days.

## Outcome (2026-12-04)

All items are done, each in its own commit, with these differences from the plan:

- P1-1: `-n` is still accepted after the command name (only not inside `exec`'s own command), since it breaks nothing and scripts use it. `sand logs` was removed rather than fixed.
- P0-3 / P2: `sand update` on a strict container relaxes it to nolan with a warning and restores strict on exit (also on failure), instead of downloading through a separate helper container.
- P2-4: the image build no longer uses host networking; `SAND_BUILD_HOST_NETWORK=1` brings it back. The new `/run/sand` tmpfs makes existing containers be recreated once on their next start (home is kept).
- P2-1: the e2e test also checks that the LAN is blocked in nolan and strict (a test server on the container's network that an unfiltered container can reach). Checked locally on debian.
- P3-2: there is no `sand status`; `sand list --json` covers it. Image builds are quiet, with the full output in `~/.config/sand/logs/` and the end of it shown on failure.
- P3-6: `sand.cmd` uses `wsl.exe --exec`. The Windows CI job checks, with a fake `wsl.exe`, that arguments with spaces and quoted `& % ^` reach WSL unchanged from cmd; from PowerShell it only reports a warning. cmd's own handling of unquoted `& | ^ % < >` can't be fixed in a .cmd file; the README says to quote them.
- P4-5: the shared variables are documented and initialised; the `UI_*` answers stay global, since every prompt caller reads them.

## Dependencies

- The settings parser (P0-1) lands before any validation of imported values (P0-2, P2-1).
- The argument-parsing helper (P1-1) lands before per-command `--help` (P1-2), `completion` (P3-5) and the command table (P4-3).
- The exit trap (P0-3) lands before the atomic firewall swap (P2-1) and the strict-mode e2e test.
- The colour and stderr change (P3-1) should land before `--json` (P3-2), so data and status are already separated.

## Phase 0: urgent security fixes for the next patch release

- [x] **P0-1 Settings parser instead of sourcing.** Closes SEC-1, SEC-8 (part).
  - Change: add `parse_cfg` in `lib/core.sh` that reads `KEY="value"` lines, accepts only `CFG_KEYS`, and rejects anything else. Use it in `load_cfg`, `ports_taken_elsewhere` (`lib/ports.sh:31`) and `cmd_import` (`lib/bundle.sh:113-114`).
  - Test: bats with a bundle whose `settings.env` contains `touch $S/PWNED`. Import must fail and the file must not exist. Add cases for unknown keys, command substitution and backticks.
  - Size: M.
- [x] **P0-2 Validate imported values.** Closes SEC-1 (rest), SEC-8. Depends on P0-1.
  - Change: validate `PORTS` (`valid_ports`), `NAME`, `NET` (in `NETS`) and `VPN` in the parser. In `firewall()` (`lib/container.sh:75`), pass `$VPN` as an argument instead of interpolating it into `sh -c`. Check the bundle tar for path traversal. Warn that the `image.tar.gz` snapshot is untrusted.
  - Test: bats for each rejected value and for a traversal member in the tar. Also test missing files in the bundle.
  - Size: M.
- [x] **P0-3 Restore the firewall on failure.** Closes SEC-2.
  - Change: in `lib/container.sh` and `lib/commands.sh`, add an exit trap, set after `bring_up` applies `nolan` and cleared by `finish_up`, that re-applies `firewall "$NET"` or stops the container. Cover `cmd_update`, setup and wipe. Print a warning when it fires.
  - Test: bats with a stubbed docker where the update step fails. Assert that the firewall is re-applied or the container is stopped.
  - Size: M.
- [x] **P0-4 Fix the README signature claim.** Closes SEC-6.
  - Change: reword README line 19 so it covers only the install script and tarball paths. Add `gpg --verify` and `sha256sum -c` steps for the deb and rpm routes to the release notes.
  - Test: none (docs).
  - Size: S.

## Phase 1: CLI correctness

- [x] **P1-1 Argument-parsing helper and global-option rules.** Closes CLI-1, CLI-2 (part), CLI-8. Depends on nothing.
  - Change: in `bin/sand` and `lib/core.sh`, add a helper that parses global `-n/--name` only before the subcommand (or after it and before the first positional). Add `usage_error` that exits 2. `exec` stops option parsing at the first non-option.
  - Test: bats for `sand exec head -n 5 f` with containers `proj` and `5` (must run in `proj`). Test that a usage error exits 2.
  - Size: M.
- [x] **P1-2 Per-command parsing and `--help`.** Closes CLI-2. Depends on P1-1.
  - Change: in `lib/commands.sh` (`cmd_up`, `cmd_down`, `cmd_rebuild`, `cmd_update`, `cmd_logs`, `cmd_shell`, `cmd_firewall`, `cmd_tui`, `cmd_cp_*`, `cmd_destroy`, `cmd_build`, `cmd_self_update`) and `lib/bundle.sh` (`cmd_export`, `cmd_import`): call the helper. Reject unknown flags and positionals, support `-h/--help`. Make `export` treat only a non-option as the output path.
  - Test: table-driven bats. Every command with `--help` prints usage, exits 0 and does not call docker (stub). Every command with a bogus flag or extra arg exits 2.
  - Size: L.
- [x] **P1-3 Check config and state before acting.** Closes CLI-7.
  - Change: use `require_cfg` in `cmd_ports` and `cmd_logs`. `cmd_down` reports "not running" for a missing container. `cmd_cp_in` checks the source path before building or starting. Decide whether `logs` is useful given `sleep infinity`, and fix or remove it.
  - Test: bats for `sand -n ghost ports` (non-zero), `down` on a missing container, and `cp-in` with a missing source (no container created).
  - Size: S.
- [x] **P1-4 Docker missing or down.** Closes CLI-6.
  - Change: in `lib/core.sh` / `lib/container.sh`, add a preflight with `command -v docker` and one `docker info`, each with a specific message. Stop `ctr_state` from mapping errors to "absent".
  - Test: bats with docker absent from PATH and with a stub whose `info` fails.
  - Size: S.

## Phase 2: robustness and supply chain

- [x] **P2-1 Atomic firewall re-apply.** Closes SEC-3. Depends on P0-3.
  - Change: in `firewall.sh` (lines 17-23, 41-53), build `SAND_OUT_NEW`, resolve the allowlist, then swap it in (or use `iptables-restore --noflush`). Run `conntrack -D` when entering strict. For `update`, run it in a helper container or stop agents first.
  - Test: strict-mode e2e in `tests/e2e.sh`: external hosts blocked, LAN and host blocked, no open window during re-apply.
  - Size: L.
- [x] **P2-2 Re-apply the firewall after restarts.** Closes SEC-4.
  - Change: move the `/run/sand/net` marker to tmpfs. `ensure_running` (and `shell`, `tui`, `exec`, `code`) re-apply the firewall when the marker or chain is missing.
  - Test: e2e that does `docker restart` and then checks the firewall state.
  - Size: M.
- [x] **P2-3 Remove the unsigned `main` fallback.** Closes SEC-5.
  - Change: in `install.sh:96-101,140-145`, separate "lookup failed" from "no release". Require `--main` for `main`. Refuse tarball-to-`main` in `lib/selfupdate.sh`.
  - Test: install tests with the `releases/latest` lookup stubbed to fail. Must not download `main`.
  - Size: S.
- [x] **P2-4 Pin image build inputs.** Closes SEC-7.
  - Change: add `image/build/tools.lock` with versions and SHA256 for mise, zellij and starship, and have `image/build/tools.sh` verify them. Pin `GLUETUN_IMAGE` by digest. Make `--network host` in `images.sh:236` opt-in.
  - Test: build check that fails on a checksum mismatch. Existing image e2e per distro.
  - Size: M.
- [x] **P2-5 Safer profile copy.** Closes ROB-1.
  - Change: in `lib/profiles.sh:16-26`, compare a sha256 manifest and check the tar exit status. Do not run `rm -rf` (`setup.sh:195`) unless verification passes.
  - Test: bats with a truncated copy (stub tar). Originals must remain.
  - Size: M.
- [x] **P2-6 Export and import flags.** Closes SEC-9.
  - Change: in `lib/bundle.sh`, add `--encrypt`, `--no-home`, `--no-system`, `--with-vpn`, `--unencrypted`, and the `SAND_BUNDLE_PASSPHRASE` / `--passphrase-file` options. Refuse unencrypted logins without `--unencrypted`. Depends on P1-2 for argument handling.
  - Test: bats for each flag and for the refusal.
  - Size: M.
- [x] **P2-7 Small robustness fixes.** Closes ROB-2.
  - Change: `flock` around `up` and setup. Write `save_cfg` to a temp file and `mv`. Handle a read-only ssh config (`editor.sh:82,99`) with a clear message and no leftover temp file. Check for `gpg` in `update_package` (`selfupdate.sh:63-65`). Quote `$bin` (`editor.sh:119`). Replace `xargs cat` in `image_fingerprint`.
  - Test: bats per item where feasible (read-only config, missing gpg, path with spaces).
  - Size: M.

## Phase 3: UX polish

- [x] **P3-1 Colour and stderr conventions.** Closes CLI-3.
  - Change: in `lib/core.sh:117-120` and `install.sh:33-36`, compute colour once per stream (TTY and no `NO_COLOR`). Send `info`, `ok` and `warn` to stderr.
  - Test: bats with `NO_COLOR=1` and with non-TTY output. No escape sequences, and stdout of `sand ports` and `sand list` contains data only.
  - Size: S.
- [x] **P3-2 Machine-readable output, quiet and debug.** Closes CLI-4. Depends on P3-1.
  - Change: `list --json` or `--format`, `status --json`, `-q`, `SAND_DEBUG=1`. Dynamic column widths in `cmd_list`. Update `tests/e2e.sh:31` to use the new output. Keep `docker build` output quiet unless debug.
  - Test: bats that `list --json` parses with a JSON tool (jq or python) for multi-agent and long-name cases.
  - Size: M.
- [x] **P3-3 ERR trap with context.** Closes CLI-5.
  - Change: an ERR trap in `bin/sand` printing the failing step and a recovery hint, with the real message from `cmd_update`.
  - Test: bats that a failing step prints the step name.
  - Size: S.
- [x] **P3-4 Confirmations.** Closes CLI-9.
  - Change: typed confirmation for `uninstall --purge`, and a confirm before `rebuild` drops a snapshot's system changes.
  - Test: bats with piped input for yes and no.
  - Size: S.
- [x] **P3-5 Completion and installer help.** Closes CLI-11, CLI-10. Depends on P1-1 (and P4-3 if done first).
  - Change: `sand completion bash|zsh|fish`, completing container names after `-n`. Heredoc help in `install.sh:49`. Replace the null-byte `$(...)` in `lib/bundle.sh` (around line 95) with `od` or `tr -d '\0'`.
  - Test: bats that completion output sources cleanly in bash. Test that `bash -s -- --help` prints help. Test an unencrypted import with no warning.
  - Size: M.
- [x] **P3-6 Platform fixes.** Closes CLI-12.
  - Change: put `opt_bin` of `openssl@3` on the Homebrew wrapper PATH (`Formula/sand-cli.rb:20-23`) and drop the unused `gnupg` dependency. `sand.cmd` uses `wsl.exe --exec`. Fix the self-update method under WSL.
  - Test: macOS and Windows install tests in CI. Add a case with spaces and `&` in arguments.
  - Size: M.

## Phase 4: readability and test debt

- [x] **P4-1 Test infrastructure.** Closes TST-1.
  - Change: pin or pre-build the test image with openssl, gpg and GNU tar so `scripts/test.sh` runs offline after the first pull.
  - Test: run `make test` with no local bats and no network.
  - Size: S.
- [x] **P4-2 Fill test gaps.** Closes TST-2 (rest), TST-3, TST-4.
  - Change: bats for `create_or_start`, `cmd_export` and `cmd_update`. Add a test that dispatch and help match. Cover the interactive setup, vpn, editor `code` launching and profiles copy and delete at unit level. Add e2e for the in-image scripts.
  - Test: these are the tests.
  - Size: L.
- [x] **P4-3 One command table.** Closes RD-4. Depends on P1-1.
  - Change: define commands, help text and completion data once and use them from `main`, `cmd_help` and the completion generator.
  - Test: the dispatch/help consistency test from P4-2.
  - Size: M.
- [x] **P4-4 Split long lines and functions.** Closes RD-1, RD-3.
  - Change: one statement per line in security paths first (`core.sh:38`, `setup.sh:157`, `cmd_import`, `load_cfg`, `cmd_rebuild`). Then split `cmd_setup` into prompt, validate and apply steps.
  - Test: existing bats and shellcheck must stay green. No behaviour change.
  - Size: L.
- [x] **P4-5 Document the globals.** Closes RD-2.
  - Change: add a "globals" section to `lib/core.sh` listing each shared variable, its owner and its readers. Make UI results local where practical.
  - Test: none (comments), shellcheck stays clean.
  - Size: S.

## Suggested next release contents

Patch release (0.2.2): P0-1 through P0-4. This fixes the import code execution, the firewall left in `nolan`, and the README claim. Consider adding P2-3 (small and security-relevant).

Minor release (0.3.0): Phase 1 (argument parsing and `--help`, which changes behaviour for scripts that pass extra arguments), P2-1, P2-2 and P3-1.

Later: the rest of Phases 2 to 4, in the order above.

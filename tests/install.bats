#!/usr/bin/env bats
# install.sh: local installs, updates, uninstall, and release signature checks with a throwaway key.
load helpers

setup() {
  common_setup
  export HOME="$BATS_TEST_TMPDIR/home"; mkdir -p "$HOME"
  export PATH="$HOME/.local/bin:$PATH"
  unset SAND_TARBALL SAND_RELEASE_DIR SAND_INSTALL_DIR SAND_BIN_DIR
  VERSION="$(cat "$REPO_ROOT/VERSION")"
}

# A signed release in $1 (key name $2): tarball + installer with the key + SHA256SUMS(.asc)
make_release() {
  local out="$1" who="${2:-release}"
  export GNUPGHOME="$BATS_TEST_TMPDIR/gpg-$who"; mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key "sand test $who <$who@example.invalid>" ed25519 sign never
  gpg --batch --armor --export >"$BATS_TEST_TMPDIR/$who.asc"
  "$REPO_ROOT/scripts/dist.sh" --worktree --key "$BATS_TEST_TMPDIR/$who.asc" --out "$out" >/dev/null
  gpg --batch --quiet --armor --detach-sign -o "$out/SHA256SUMS.asc" "$out/SHA256SUMS"
  unset GNUPGHOME
}

@test "installs from a local tarball, links sand, records the method" {
  "$REPO_ROOT/scripts/dist.sh" --worktree --key /nonexistent --out "$BATS_TEST_TMPDIR/d" 2>/dev/null
  SAND_TARBALL="$BATS_TEST_TMPDIR/d/sand-cli-$VERSION.tar.gz" run bash "$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]
  run sand version; [ "$output" = "sand $VERSION" ]
  [ -L "$HOME/.local/bin/sand" ]
  grep -qx method=local "$HOME/.local/share/sand-cli/.install-info"
  [ ! -e "$HOME/.local/share/sand-cli/tests" ]   # dev-only files are not shipped
}

@test "uninstall removes the code and the link but keeps settings" {
  "$REPO_ROOT/scripts/dist.sh" --worktree --key /nonexistent --out "$BATS_TEST_TMPDIR/d" 2>/dev/null
  SAND_TARBALL="$BATS_TEST_TMPDIR/d/sand-cli-$VERSION.tar.gz" bash "$REPO_ROOT/install.sh" >/dev/null 2>&1
  mkdir -p "$SAND_CONFIG_DIR/instances"; touch "$SAND_CONFIG_DIR/instances/keep.env"
  run bash "$REPO_ROOT/install.sh" --uninstall
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/share/sand-cli" ] && [ ! -e "$HOME/.local/bin/sand" ]
  [ -f "$SAND_CONFIG_DIR/instances/keep.env" ]
}

@test "a correctly signed release installs" {
  make_release "$BATS_TEST_TMPDIR/rel"
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run bash "$BATS_TEST_TMPDIR/rel/install.sh"
  [ "$status" -eq 0 ]; [[ "$output" == *"Signature and checksum verified"* ]]
  grep -qx method=tarball "$HOME/.local/share/sand-cli/.install-info"
}

@test "a tampered tarball is refused and nothing is installed" {
  make_release "$BATS_TEST_TMPDIR/rel"
  echo tampered >>"$BATS_TEST_TMPDIR/rel/sand-cli-$VERSION.tar.gz"
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run bash "$BATS_TEST_TMPDIR/rel/install.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"Checksum mismatch"* ]]
  [ ! -e "$HOME/.local/share/sand-cli" ]
}

@test "checksums signed by another key are refused" {
  make_release "$BATS_TEST_TMPDIR/rel" release
  make_release "$BATS_TEST_TMPDIR/evil" attacker
  cp "$BATS_TEST_TMPDIR/evil/SHA256SUMS.asc" "$BATS_TEST_TMPDIR/rel/SHA256SUMS.asc"
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run bash "$BATS_TEST_TMPDIR/rel/install.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"no valid signature"* ]]
  [ ! -e "$HOME/.local/share/sand-cli" ]
}

@test "an installer without a release key refuses to install a release" {
  make_release "$BATS_TEST_TMPDIR/rel"
  mkdir -p "$BATS_TEST_TMPDIR/bare"; cp "$REPO_ROOT/install.sh" "$BATS_TEST_TMPDIR/bare/"   # no keys/ beside it
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run bash "$BATS_TEST_TMPDIR/bare/install.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"no release key"* ]]
}

@test "self-update of a release install verifies with the key shipped inside it" {
  make_release "$BATS_TEST_TMPDIR/rel"
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" bash "$BATS_TEST_TMPDIR/rel/install.sh" >/dev/null 2>&1
  # a release tarball ships the public key in keys/; the test tree has none, so put the throwaway one there
  mkdir -p "$HOME/.local/share/sand-cli/keys"; cp "$BATS_TEST_TMPDIR/release.asc" "$HOME/.local/share/sand-cli/keys/sand-release.asc"
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run sand self-update --force
  [ "$status" -eq 0 ]; [[ "$output" == *"Signature and checksum verified"* ]]
}

@test "the repository name is only TxJson/sand-cli" {
  run grep -rIl 'TxJson/Sandlada' "$REPO_ROOT" --exclude-dir=.git --exclude-dir=tests
  [ "$status" -ne 0 ]
}

@test "sand uninstall removes a tarball install, keeps settings" {
  "$REPO_ROOT/scripts/dist.sh" --worktree --key /nonexistent --out "$BATS_TEST_TMPDIR/d" 2>/dev/null
  SAND_TARBALL="$BATS_TEST_TMPDIR/d/sand-cli-$VERSION.tar.gz" bash "$REPO_ROOT/install.sh" >/dev/null 2>&1
  make_instance keep
  run sand uninstall --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/share/sand-cli" ] && [ ! -e "$HOME/.local/bin/sand" ]
  [ -f "$SAND_CONFIG_DIR/instances/keep.env" ]
}

@test "sand uninstall --purge also deletes containers and settings" {
  "$REPO_ROOT/scripts/dist.sh" --worktree --key /nonexistent --out "$BATS_TEST_TMPDIR/d" 2>/dev/null
  SAND_TARBALL="$BATS_TEST_TMPDIR/d/sand-cli-$VERSION.tar.gz" bash "$REPO_ROOT/install.sh" >/dev/null 2>&1
  make_instance gone
  run sand uninstall --purge --yes
  [ "$status" -eq 0 ]; [[ "$output" == *"Destroyed 'gone'"* ]]
  [ ! -e "$SAND_CONFIG_DIR" ] && [ ! -e "$HOME/.local/share/sand-cli" ]
  grep -q "docker rm -f sand-gone" "$FAKE_DOCKER_LOG" || grep -q "sand-gone" "$FAKE_DOCKER_LOG"
}

@test "sand uninstall from a developer checkout only removes the link" {
  mkdir -p "$HOME/.local/bin"; ln -s "$REPO_ROOT/bin/sand" "$HOME/.local/bin/sand"
  run sand uninstall --yes
  [ "$status" -eq 0 ]; [ ! -e "$HOME/.local/bin/sand" ]; [ -x "$REPO_ROOT/bin/sand" ]
}

@test "sand uninstall without a terminal or --yes refuses" {
  run "$REPO_ROOT/bin/sand" uninstall </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"pass --yes"* ]]
}

@test "install.sh --uninstall refuses to delete a folder it did not install" {
  mkdir -p "$BATS_TEST_TMPDIR/mine/bin"; touch "$BATS_TEST_TMPDIR/mine/precious"
  SAND_INSTALL_DIR="$BATS_TEST_TMPDIR/mine" run bash "$REPO_ROOT/install.sh" --uninstall
  [ "$status" -ne 0 ]; [ -f "$BATS_TEST_TMPDIR/mine/precious" ]
}

@test "the installer never falls back to unsigned code on its own" {
  export FAKE_CURL_LOG="$BATS_TEST_TMPDIR/curl.log"
  PATH="$REPO_ROOT/tests/curlbin:$PATH" FAKE_CURL_LATEST=fail run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"Could not reach GitHub"* ]]
  PATH="$REPO_ROOT/tests/curlbin:$PATH" FAKE_CURL_LATEST=https://github.com/TxJson/sand-cli/releases run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]; [[ "$output" == *"no release yet"*"--main"* ]]
  ! grep -q codeload "$FAKE_CURL_LOG"
  [ ! -e "$HOME/.local/share/sand-cli" ]
  PATH="$REPO_ROOT/tests/curlbin:$PATH" run bash "$REPO_ROOT/install.sh" --main
  grep -q codeload "$FAKE_CURL_LOG"
}

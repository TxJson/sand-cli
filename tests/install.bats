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
  SAND_RELEASE_DIR="$BATS_TEST_TMPDIR/rel" run bash "$REPO_ROOT/install.sh"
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

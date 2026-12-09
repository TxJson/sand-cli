#!/usr/bin/env bash
# Unit tests (bats) and terminal UI tests (python). Uses a local bats, or a test container:
# a pinned bats image plus the tools the tests need, built once and reused, so later runs work
# offline. The container gets a copy of the tree (SELinux relabelling only touches the copy)
# and no network.
#   scripts/test.sh [bats files...]     (default: all of tests/)
set -euo pipefail
cd "$(dirname "$0")/.."
command -v bats >/dev/null || command -v docker >/dev/null || {
  echo "✗ needs bats, or Docker to run it in a container. Install bats (dnf: bats, apt/brew: bats)" >&2; exit 1; }

BATS_IMAGE="bats/bats:1.14.0@sha256:5322b877351fda0cc435de8c6116de7d0a2ec79d7c680132a0ef329a633bc66f"
TEST_IMAGE="sand-cli-test:bats-1.14.0"   # rebuilt when this script's package list changes
PACKAGES="openssl coreutils gnupg tar findutils python3 util-linux openssh-keygen"

if command -v bats >/dev/null; then
  bats "${@:-tests/}"
else
  tag="$TEST_IMAGE-$(printf '%s %s' "$BATS_IMAGE" "$PACKAGES" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -c1-8)"
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    echo "==> building the test image $tag (once)" >&2
    printf 'FROM %s\nRUN apk add -q --no-cache %s\n' "$BATS_IMAGE" "$PACKAGES" | docker build -q -t "$tag" - >/dev/null
  fi
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  tar --exclude=./.git --exclude=./dist -cf - . | tar -xf - -C "$tmp"
  # as a user with this uid, not root: some tests check what happens when a file can't be written
  # (a real account, since ssh-keygen refuses a uid without one)
  docker run --rm --network none -e UID_="$(id -u)" -e SAND_BIN -v "$tmp:/repo:z" -w /repo --entrypoint sh "$tag" -c '
    [ "$UID_" = 0 ] && exec bats "$@"
    adduser -D -H -h /tmp -u "$UID_" tester 2>/dev/null || true
    exec su tester -s /bin/sh -c "cd /repo && exec bats \"\$@\"" -- sh "$@"' sh "${@:-tests/}"
fi
python3 -I -m unittest discover -s tests -p 'test_*.py'

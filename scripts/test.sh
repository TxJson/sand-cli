#!/usr/bin/env bash
# Unit tests (bats) and terminal UI tests (python). Uses a local bats, or a test container:
# a pinned bats image plus the tools the tests need, built once and reused, so later runs work
# offline. The container gets a copy of the tree (SELinux relabelling only touches the copy)
# and no network.
#   scripts/test.sh [bats files...]     (default: all of tests/)
set -euo pipefail
cd "$(dirname "$0")/.."

BATS_IMAGE="bats/bats:1.14.0@sha256:5322b877351fda0cc435de8c6116de7d0a2ec79d7c680132a0ef329a633bc66f"
TEST_IMAGE="sand-cli-test:bats-1.14.0"   # rebuilt when this script's package list changes
PACKAGES="openssl coreutils gnupg tar findutils python3 util-linux"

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
  docker run --rm --network none -v "$tmp:/repo:z" -w /repo "$tag" "${@:-tests/}"
fi
python3 -I -m unittest discover -s tests -p 'test_*.py'

#!/usr/bin/env bash
# Unit tests (bats) and terminal UI tests (python). Uses a local bats, or the bats container
# with a copy of the tree (so SELinux relabelling only touches the copy).
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v bats >/dev/null; then
  bats tests/
else
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  tar --exclude=./.git --exclude=./dist -cf - . | tar -xf - -C "$tmp"
  docker run --rm --network host -v "$tmp:/repo:z" -w /repo --entrypoint bash bats/bats:latest \
    -c 'apk add -q --no-cache openssl coreutils gnupg tar findutils python3 >/dev/null && bats tests/'
fi
python3 -I -m unittest discover -s tests -p 'test_*.py'

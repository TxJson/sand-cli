#!/usr/bin/env bash
# Lint every script with shellcheck (warning level). Uses a local shellcheck, or the official
# container (files go in on stdin, so SELinux hosts need no volume relabelling).
set -euo pipefail
cd "$(dirname "$0")/.."
command -v shellcheck >/dev/null || command -v docker >/dev/null || {
  echo "✗ needs shellcheck, or Docker to run it in a container. Install shellcheck (dnf: ShellCheck, apt/brew: shellcheck)" >&2; exit 1; }

posix=(image/build/packages.sh image/build/families/*.sh lib/sh/*.sh)
bash_files=(bin/sand lib/*.sh install.sh scripts/*.sh tests/e2e.sh image/build/tools.sh image/build/user.sh
            image/rootfs/opt/sand/firewall.sh image/rootfs/usr/local/bin/*
            .github/actions/install-test/linux.sh tests/bin/docker tests/fwbin/iptables tests/fwbin/getent tests/curlbin/curl)
# cross-module globals are defined in other lib/ files
excludes="SC2154,SC2034,SC1091"

check() { # shell file
  if command -v shellcheck >/dev/null; then shellcheck -s "$1" -S warning -e "$excludes" -f gcc "$2"
  else docker run --rm -i --network none koalaman/shellcheck:stable -s "$1" -S warning -e "$excludes" -f gcc - <"$2" | sed "s#^-:#$2:#"; fi
}

out=""
for f in "${posix[@]}"; do out+="$(check sh "$f" || true)"; done
for f in "${bash_files[@]}"; do [ -f "$f" ] && out+="$(check bash "$f" || true)"; done
if [ -n "$out" ]; then printf '%s\n' "$out"; echo "✗ shellcheck found problems" >&2; exit 1; fi
echo "✓ shellcheck: ${#posix[@]} sh + ${#bash_files[@]} bash scripts clean"

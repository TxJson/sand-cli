#!/usr/bin/env bash
# Distro-independent tools, installed from upstream releases into /usr/local/bin.
# Every download is pinned in tools.lock (URL and SHA-256 per architecture) and checked before
# it is unpacked: nothing is piped from the internet into a shell. Refresh the pins with
# scripts/update-tools.sh.
set -euo pipefail

arch="$(uname -m)"   # x86_64 | aarch64
here="$(cd "$(dirname "$0")" && pwd)"
lock="$here/tools.lock"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

install_tool() { # tool [binary name, default tool]: download, verify, unpack, install the binary
  local tool="$1" bin="${2:-$1}" url sum file found
  IFS='|' read -r _ _ url sum < <(grep -E "^$tool\|$arch\|" "$lock") || true
  [ -n "${url:-}" ] && [ -n "${sum:-}" ] || { echo "tools.lock has no $tool for $arch" >&2; exit 1; }
  file="$tmp/$tool.tar.gz"
  curl -fsSL "$url" -o "$file"
  [ "$(sha256_of "$file")" = "$sum" ] || { echo "checksum mismatch for $url" >&2; exit 1; }
  mkdir -p "$tmp/$tool"; tar -xzf "$file" -C "$tmp/$tool"
  found="$(find "$tmp/$tool" -type f -name "$bin" | head -1)"
  [ -n "$found" ] || { echo "no $bin in $url" >&2; exit 1; }
  install -m 0755 "$found" "/usr/local/bin/$bin"
}

install_tool mise
install_tool zellij
install_tool gum
install_tool starship
# GitHub CLI: from the distro where available, otherwise the pinned upstream release
command -v gh >/dev/null || install_tool gh

mise --version; zellij --version; gum --version; starship --version

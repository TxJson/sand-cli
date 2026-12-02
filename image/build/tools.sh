#!/usr/bin/env bash
# Distro-independent tools, installed from upstream releases into /usr/local/bin.
set -euo pipefail

arch="$(uname -m)"   # x86_64 | aarch64
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

latest_tag() { # owner/repo -> tag name (follows the /releases/latest redirect, no API rate limit)
  curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest" | sed 's#.*/tag/##'
}

# mise
curl -fsSL https://mise.run | MISE_INSTALL_PATH=/usr/local/bin/mise sh

# zellij
curl -fsSL "https://github.com/zellij-org/zellij/releases/latest/download/zellij-${arch}-unknown-linux-musl.tar.gz" \
  | tar -xz -C /usr/local/bin zellij

# gum
tag="$(latest_tag charmbracelet/gum)"; ver="${tag#v}"
garch="$arch"; [ "$arch" = aarch64 ] && garch=arm64
curl -fsSL "https://github.com/charmbracelet/gum/releases/download/${tag}/gum_${ver}_Linux_${garch}.tar.gz" | tar -xz -C "$tmp"
install -m 0755 "$(find "$tmp" -type f -name gum | head -1)" /usr/local/bin/gum

# starship
curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b /usr/local/bin >/dev/null

# GitHub CLI: from the distro where available, otherwise the upstream release
if ! command -v gh >/dev/null; then
  tag="$(latest_tag cli/cli)"; ver="${tag#v}"
  harch=amd64; [ "$arch" = aarch64 ] && harch=arm64
  curl -fsSL "https://github.com/cli/cli/releases/download/${tag}/gh_${ver}_linux_${harch}.tar.gz" | tar -xz -C "$tmp"
  install -m 0755 "$tmp/gh_${ver}_linux_${harch}/bin/gh" /usr/local/bin/gh
fi

mise --version; zellij --version; gum --version; starship --version

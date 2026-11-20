#!/usr/bin/env bash
# Install system packages for the selected distro.
set -euo pipefail
os="$1"

case "$os" in
  ubuntu|debian)
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get install -y --no-install-recommends \
      bash bash-completion build-essential ca-certificates curl wget git git-lfs sudo \
      less procps psmisc iproute2 iptables iputils-ping openssh-client openssh-server unzip zip xz-utils bzip2 \
      file tar gzip nano neovim ripgrep fd-find bat fzf jq tree htop btop tmux pkg-config \
      libssl-dev openssl zlib1g-dev python3 gnupg dnsutils rsync gh locales tzdata man-db
    # Debian/Ubuntu ship these under different binary names
    ln -sf "$(command -v fdfind)" /usr/local/bin/fd
    ln -sf "$(command -v batcat)" /usr/local/bin/bat
    rm -f /etc/ssh/ssh_host_*   # system sshd is unused; sandlada runs its own as the dev user
    rm -rf /var/lib/apt/lists/*
    ;;
  fedora)
    dnf -y install --setopt=install_weak_deps=False \
      bash bash-completion gcc gcc-c++ make ca-certificates curl wget git git-lfs sudo \
      less procps-ng psmisc iproute iptables-nft iputils openssh-clients openssh-server unzip zip xz bzip2 \
      file tar gzip findutils which hostname nano neovim ripgrep fd-find bat fzf jq tree htop \
      btop tmux pkgconf openssl openssl-devel zlib-devel python3 gnupg2 bind-utils rsync gh \
      glibc-langpack-en man-db
    dnf clean all
    ;;
  arch)
    # pacman's download sandbox (Landlock) is not always available inside containers
    sed -i 's/^#\?DisableSandbox.*/DisableSandbox/' /etc/pacman.conf
    grep -q '^DisableSandbox' /etc/pacman.conf || sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
    pacman -Syu --noconfirm --needed \
      bash bash-completion base-devel ca-certificates curl wget git git-lfs sudo \
      less procps-ng psmisc iproute2 iptables-nft iputils openssh unzip zip xz bzip2 \
      file tar gzip which nano neovim ripgrep fd bat fzf jq tree htop btop tmux \
      openssl zlib python gnupg bind rsync github-cli man-db
    pacman -Scc --noconfirm
    ;;
  *)
    echo "Unsupported OS: $os" >&2; exit 1 ;;
esac

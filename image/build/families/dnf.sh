# Fedora, and RHEL rebuilds (Rocky, AlmaLinux, CentOS Stream) with EPEL for the extras
# libatomic: Node.js (installed by mise) needs it since v26
REQUIRED="bash ca-certificates curl git sudo iproute iptables-nft openssh-server openssh-clients procps-ng psmisc
  tar gzip xz unzip less findutils which hostname libatomic"
OPTIONAL="bash-completion gcc gcc-c++ make wget git-lfs iputils zip bzip2 file nano neovim ripgrep fd-find bat
  fzf jq tree htop btop tmux pkgconf openssl openssl-devel zlib-devel python3 gnupg2 bind-utils rsync gh
  glibc-langpack-en man-db"

fam_prepare() {
  . /etc/os-release
  if [ "$ID" != fedora ]; then
    dnf -y install epel-release || echo "! EPEL unavailable: some extras will be skipped" >&2
    { dnf -y install dnf-plugins-core && dnf config-manager --set-enabled crb; } 2>/dev/null || true
  fi
  dnf -y makecache
}
fam_available() { [ -n "$(dnf -q repoquery --available --qf '%{name}\n' "$1" 2>/dev/null)" ]; }
fam_install() { dnf -y install --setopt=install_weak_deps=False "$@"; }
fam_finish() { dnf clean all; }

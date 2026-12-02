# Debian, Ubuntu and derivatives (Mint, Pop!_OS, ...)
# libatomic: Node.js (installed by mise) needs it since v26
REQUIRED="bash ca-certificates curl git sudo iproute2 iptables openssh-server openssh-client procps psmisc
  tar gzip xz-utils unzip less locales tzdata libatomic1"
OPTIONAL="bash-completion build-essential wget git-lfs iputils-ping zip bzip2 file nano neovim ripgrep fd-find
  bat fzf jq tree htop btop tmux pkg-config libssl-dev openssl zlib1g-dev python3 gnupg dnsutils rsync gh man-db"

fam_prepare() { export DEBIAN_FRONTEND=noninteractive; apt-get update; }
fam_available() { apt-cache show "$1" >/dev/null 2>&1; }
fam_install() { apt-get install -y --no-install-recommends "$@"; }
fam_finish() {
  # Debian/Ubuntu ship these under different binary names
  if command -v fdfind >/dev/null; then ln -sf "$(command -v fdfind)" /usr/local/bin/fd; fi
  if command -v batcat >/dev/null; then ln -sf "$(command -v batcat)" /usr/local/bin/bat; fi
  rm -f /etc/ssh/ssh_host_*   # the system sshd is unused; sand runs its own as the dev user
  rm -rf /var/lib/apt/lists/*
}

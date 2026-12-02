# Alpine Linux (experimental: musl instead of glibc, so some agents' prebuilt binaries may not run)
# libatomic: Node.js (installed by mise) needs it since v26
REQUIRED="bash ca-certificates curl git sudo shadow iproute2 iptables ip6tables openssh-server openssh-client
  procps psmisc tar gzip xz unzip less coreutils findutils musl-utils tzdata libatomic"
OPTIONAL="bash-completion build-base wget git-lfs iputils zip bzip2 file nano neovim ripgrep fd bat fzf jq tree
  htop btop tmux pkgconf openssl openssl-dev zlib-dev python3 gnupg bind-tools rsync github-cli man-db
  libstdc++ libgcc gcompat"

fam_prepare() { apk update; }
fam_available() { apk add --simulate "$1" >/dev/null 2>&1; }
fam_install() { apk add --no-cache "$@"; }
fam_finish() { rm -f /etc/ssh/ssh_host_*; rm -rf /var/cache/apk/*; }

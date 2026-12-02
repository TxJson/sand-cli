# Arch Linux and derivatives (Manjaro, EndeavourOS, ...)
REQUIRED="bash ca-certificates curl git sudo iproute2 iptables-nft openssh procps-ng psmisc tar gzip xz unzip
  less which"
OPTIONAL="bash-completion base-devel wget git-lfs iputils zip bzip2 file nano neovim ripgrep fd bat fzf jq tree
  htop btop tmux openssl zlib python gnupg bind rsync github-cli man-db"

fam_prepare() {
  # pacman's download sandbox (Landlock) is not always available inside containers
  sed -i 's/^#\?DisableSandbox.*/DisableSandbox/' /etc/pacman.conf
  grep -q '^DisableSandbox' /etc/pacman.conf || sed -i '/^\[options\]/a DisableSandbox' /etc/pacman.conf
  pacman -Syu --noconfirm
}
fam_available() { pacman -Si "$1" >/dev/null 2>&1; }
fam_install() { pacman -S --noconfirm --needed "$@"; }
fam_finish() { pacman -Scc --noconfirm; }

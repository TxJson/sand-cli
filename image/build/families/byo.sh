# "Bring your own image": install nothing, only check that the image already has what sand needs.
NEEDED="bash sudo curl git tar gzip iptables getent useradd groupadd userdel pgrep sshd ssh-keygen"

fam_prepare() {
  missing=""
  for c in $NEEDED; do
    command -v "$c" >/dev/null 2>&1 || [ -x "/usr/sbin/$c" ] || [ -x "/sbin/$c" ] || missing="$missing $c"
  done
  if [ -n "$missing" ]; then
    echo "This image is missing commands sand needs:$missing" >&2
    echo "Install them in your image (or pick a supported distro) and try again." >&2
    exit 1
  fi
}
fam_available() { return 1; }
fam_install() { :; }
fam_finish() { :; }

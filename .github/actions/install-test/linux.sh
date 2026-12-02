#!/usr/bin/env bash
# Installs the release files in DIST in a fresh container per package format and runs sand there.
# Runs every install even when one fails, then fails if any did.
#   linux.sh DIST
set -uo pipefail
dist="$1"; failed=()

try() { # label image; the install commands come on stdin
  local label="$1" image="$2" script
  # shellcheck disable=SC2016  # expanded inside the container
  script="$(printf 'set -e\n'; cat; printf '%s\n' 'sand help >/dev/null' 'echo "installed: $(sand version)"')"
  echo "::group::$label ($image)"
  if docker run --rm -i -v "$dist:/dist:ro" "$image" sh -s <<<"$script"; then echo "::endgroup::"
  else echo "::endgroup::"; echo "::error::install failed: $label ($image)"; failed+=("$label"); fi
}

try rpm fedora:44 <<'EOF'
dnf -yq install --setopt=install_weak_deps=False /dist/*.noarch.rpm
rpm --import /dist/sand-release.asc && rpm -K /dist/*.noarch.rpm
EOF

try deb ubuntu:26.04 <<'EOF'
apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq /dist/*_all.deb
EOF

try deb debian:trixie <<'EOF'
apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -yqq /dist/*_all.deb
EOF

try pacman archlinux:latest <<'EOF'
pacman -Sy --noconfirm >/dev/null && pacman-key --init && pacman-key --add /dist/sand-release.asc
pacman-key --lsign-key "$(gpg --with-colons --import-options show-only --import /dist/sand-release.asc | awk -F: '$1=="fpr"{print $10;exit}')"
pacman -U --noconfirm /dist/*.pkg.tar.zst
EOF

try install.sh ubuntu:26.04 <<'EOF'
apt-get update -qq && apt-get install -yqq curl gnupg tar >/dev/null
if [ -f /dist/SHA256SUMS.asc ]; then SAND_RELEASE_DIR=/dist bash /dist/install.sh
else echo 'unsigned build: installing the tarball unverified'; SAND_TARBALL=$(ls /dist/sand-cli-*.tar.gz) bash /dist/install.sh; fi
ln -s /root/.local/bin/sand /usr/local/bin/sand
EOF

[ ${#failed[@]} -eq 0 ] || { echo "✗ failed: ${failed[*]}" >&2; exit 1; }
echo "✓ every Linux install works"

#!/usr/bin/env bash
# Installs the release files in DIST in a fresh container per package format and runs sand there.
# Runs every install even when one fails, then fails if any did.
#   linux.sh DIST
set -uo pipefail
dist="$1"; failed=()

try() { # label image [root-only]; the install commands come on stdin
  local label="$1" image="$2" as_user=1 script cid ok=0
  [ "${3:-}" = root-only ] && as_user=0
  # shellcheck disable=SC2016  # expanded inside the container
  script="$(printf 'set -e\n'; cat; printf '%s\n' 'sand help >/dev/null' 'echo "installed: $(sand version)"')"
  echo "::group::$label ($image)"
  cid="$(docker run -d -v "$dist:/dist:ro" --entrypoint sleep "$image" infinity)"
  if docker exec -i "$cid" sh -s <<<"$script"; then
    ok=1
    # packages are run by ordinary users: files only root can read pass the check above, not this one
    # shellcheck disable=SC2016
    [ $as_user = 0 ] || docker exec -u 65534:65534 -e HOME=/tmp "$cid" sh -c 'sand help >/dev/null && echo "as a normal user: $(sand version)"' || ok=0
  fi
  docker rm -f "$cid" >/dev/null
  echo "::endgroup::"
  [ $ok = 1 ] || { echo "::error::install failed: $label ($image)"; failed+=("$label"); }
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

try install.sh ubuntu:26.04 root-only <<'EOF'   # installs into root's own home
apt-get update -qq && apt-get install -yqq curl gnupg tar >/dev/null
if [ -f /dist/SHA256SUMS.asc ]; then SAND_RELEASE_DIR=/dist bash /dist/install.sh
else echo 'unsigned build: installing the tarball unverified'; SAND_TARBALL=$(ls /dist/sand-cli-*.tar.gz) bash /dist/install.sh; fi
ln -s /root/.local/bin/sand /usr/local/bin/sand
EOF

[ ${#failed[@]} -eq 0 ] || { echo "✗ failed: ${failed[*]}" >&2; exit 1; }
echo "✓ every Linux install works"

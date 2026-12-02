#!/bin/sh
# Install system packages for one distro family. POSIX sh on purpose: some base images
# (Alpine) have no bash until this script installs it.
#   packages.sh <family>     family = apt | dnf | pacman | apk | byo | <your own>
# Each family file in families/ (built in, or yours from ~/.config/sand/families) sets
#   REQUIRED  packages sand cannot work without (the build fails if one is missing)
#   OPTIONAL  nice-to-have packages (missing ones are skipped with a warning)
# and defines fam_prepare, fam_available <pkg>, fam_install <pkg>..., fam_finish.
set -eu
family="$1"
dir="$(dirname "$0")/families"
[ -f "$dir/$family.sh" ] || { echo "Unknown distro family '$family' (no $dir/$family.sh)" >&2; exit 1; }
# shellcheck source=/dev/null
. "$dir/$family.sh"

fam_prepare
# shellcheck disable=SC2086 # word splitting of the package lists is intended
[ -z "${REQUIRED:-}" ] || fam_install $REQUIRED

available="" skipped=""
for p in ${OPTIONAL:-}; do
  if fam_available "$p"; then available="$available $p"; else skipped="$skipped $p"; fi
done
# shellcheck disable=SC2086
[ -z "$available" ] || fam_install $available
[ -z "$skipped" ] || echo "! skipped packages not available for this distro/version:$skipped" >&2
fam_finish

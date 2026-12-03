#!/usr/bin/env bash
# Build the release files into dist/ (used by `make dist` and the release workflow):
#   sand-cli-VERSION.tar.gz   the code: git archive of HEAD (--worktree: the working tree)
#   install.sh                the installer, with the release public key embedded
#   SHA256SUMS                checksums of every file in dist/ (scripts/sums.sh)
# usage: scripts/dist.sh [--worktree] [--key FILE] [--out DIR]
set -euo pipefail
cd "$(dirname "$0")/.."
worktree=0 key=keys/sand-release.asc out=dist
while [ $# -gt 0 ]; do
  case "$1" in
    --worktree) worktree=1 ;; --key) key="$2"; shift ;; --out) out="$2"; shift ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac; shift
done
version="$(cat VERSION)"; name="sand-cli-$version"
mkdir -p "$out"; rm -f "$out/$name.tar.gz" "$out/install.sh"

# What ships: everything except the paths marked export-ignore in .gitattributes
if [ $worktree = 1 ] || ! git rev-parse --git-dir >/dev/null 2>&1; then
  mapfile -t ignore < <(awk '$2=="export-ignore" {sub("/$","",$1); print $1}' .gitattributes)
  ex=(--exclude=./.git --exclude="./$out"); for p in "${ignore[@]}"; do ex+=(--exclude="./$p"); done
  tar "${ex[@]}" --transform "s,^\.,$name," --sort=name --owner=0 --group=0 --numeric-owner --mode=u+rwX,go+rX,go-w -czf "$out/$name.tar.gz" .
else
  git archive --format=tar.gz --prefix="$name/" -o "$out/$name.tar.gz" HEAD
fi

# installer with the public key filled in
if [ -f "$key" ]; then
  awk -v keyfile="$key" '
    /^RELEASE_KEY="\$\(cat <<'\''SAND_RELEASE_KEY'\''$/ { print; while ((getline l < keyfile) > 0) print l; skip=1; next }
    skip && /^SAND_RELEASE_KEY$/ { skip=0 }
    !skip { print }' install.sh >"$out/install.sh"
  grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$out/install.sh" || { echo "✗ could not embed $key into install.sh" >&2; exit 1; }
else
  echo "! $key not found: dist/install.sh has no release key and can only install from main or local files" >&2
  cp install.sh "$out/install.sh"
fi
chmod 0755 "$out/install.sh"
scripts/sums.sh "$out"
echo "✓ $out/$name.tar.gz, $out/install.sh, $out/SHA256SUMS"

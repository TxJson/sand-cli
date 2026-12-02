#!/usr/bin/env bash
# Sign the release files in dist/ with the release key (the release workflow runs this):
#   *.pkg.tar.zst.sig   detached signature for the Arch package
#   SHA256SUMS          rewritten to cover every file
#   SHA256SUMS.asc      detached, armored signature: what install.sh and self-update verify
# The private key comes from RELEASE_GPG_PRIVATE_KEY (armored) with RELEASE_GPG_PASSPHRASE.
# It must match the public key in keys/sand-release.asc, or nothing is signed.
# usage: scripts/sign.sh [--out DIR]
set -euo pipefail
cd "$(dirname "$0")/.."
out=dist; [ "${1:-}" = --out ] && out="$2"
: "${RELEASE_GPG_PRIVATE_KEY:?RELEASE_GPG_PRIVATE_KEY is not set (add it to the 'release' environment secrets)}"
: "${RELEASE_GPG_PASSPHRASE:?RELEASE_GPG_PASSPHRASE is not set}"
[ -f keys/sand-release.asc ] || { echo "✗ keys/sand-release.asc missing: run 'make release-key' first" >&2; exit 1; }

export GNUPGHOME; GNUPGHOME="$(mktemp -d)"; chmod 700 "$GNUPGHOME"
trap 'gpgconf --kill gpg-agent 2>/dev/null || true; rm -rf "$GNUPGHOME"' EXIT
printf '%s\n' "$RELEASE_GPG_PRIVATE_KEY" | gpg --batch --quiet --import
fpr_secret="$(gpg --batch --with-colons --list-secret-keys | awk -F: '$1=="fpr" {print $10; exit}')"
fpr_public="$(gpg --batch --with-colons --import-options show-only --import keys/sand-release.asc | awk -F: '$1=="fpr" {print $10; exit}')"
[ -n "$fpr_secret" ] && [ "$fpr_secret" = "$fpr_public" ] \
  || { echo "✗ the signing key ($fpr_secret) is not the published release key ($fpr_public)" >&2; exit 1; }

sign() { printf '%s' "$RELEASE_GPG_PASSPHRASE" | gpg --batch --yes --quiet --pinentry-mode loopback --passphrase-fd 0 "$@"; }
for p in "$out"/*.pkg.tar.zst; do [ -e "$p" ] && sign --detach-sign -o "$p.sig" "$p" && echo "✓ $(basename "$p").sig"; done
scripts/sums.sh "$out"
sign --armor --detach-sign -o "$out/SHA256SUMS.asc" "$out/SHA256SUMS"
gpg --batch --quiet --verify "$out/SHA256SUMS.asc" "$out/SHA256SUMS"
echo "✓ SHA256SUMS.asc (key $fpr_secret)"

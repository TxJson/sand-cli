#!/usr/bin/env bash
# Create the project's release signing key (once), or renew its expiry (--renew).
# The key lives in your own GnuPG keyring; only its PUBLIC half is written to the repo
# (keys/sand-release.asc). This script never uploads anything: it prints the commands
# that put the private key into the GitHub 'release' environment, for you to run.
# usage: scripts/release-key.sh [--renew]
set -euo pipefail
cd "$(dirname "$0")/.."
uid="sand-cli release signing key"
pub=keys/sand-release.asc

fpr_of_uid() { gpg --batch --with-colons --list-secret-keys "$uid" 2>/dev/null | awk -F: '$1=="fpr" {print $10; exit}'; }

if [ "${1:-}" = --renew ]; then
  fpr="$(fpr_of_uid)"; [ -n "$fpr" ] || { echo "✗ no secret key '$uid' in your keyring" >&2; exit 1; }
  gpg --quick-set-expire "$fpr" 2y
  gpg --quick-set-expire "$fpr" 2y '*'
else
  [ -z "$(fpr_of_uid)" ] || { echo "✗ a key '$uid' already exists in your keyring; use --renew to extend it" >&2; exit 1; }
  echo "==> Generating an ed25519 signing key, valid for 2 years. gpg will ask for a passphrase."
  gpg --quick-gen-key "$uid" ed25519 sign 2y
  fpr="$(fpr_of_uid)"
fi

mkdir -p keys
gpg --armor --export "$fpr" >"$pub"
echo "✓ public key written to $pub (fingerprint $fpr): commit it"
cat <<EOF

Next, add the private key and its passphrase as secrets of the GitHub environment 'release'
(Settings > Environments > release; add yourself as a required reviewer):

  gpg --armor --export-secret-keys $fpr | gh secret set RELEASE_GPG_PRIVATE_KEY --env release --repo TxJson/sand-cli
  gh secret set RELEASE_GPG_PASSPHRASE --env release --repo TxJson/sand-cli

Keep an offline backup of the private key:
  gpg --armor --export-secret-keys $fpr > sand-release-PRIVATE.asc   # store it somewhere safe, then delete
EOF

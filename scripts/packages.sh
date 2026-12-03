#!/usr/bin/env bash
# Build every installer from the release tarball in dist/ (run scripts/dist.sh first):
#   sand-cli-V-1.noarch.rpm, sand-cli_V_all.deb, sand-cli-V-1-any.pkg.tar.zst   (nFPM)
#   sand-cli.rb                       Homebrew formula pointing at the release tarball
#   install.ps1, sand-cli-V-windows.zip   Windows installer (runs sand inside WSL2)
# Signing: set SAND_SIGNING_KEY to an armored private key file (and NFPM_PASSPHRASE) to sign
# the rpm and deb. Without it the packages are built unsigned (fine for local tests).
# usage: scripts/packages.sh [--out DIR]
set -euo pipefail
umask 022   # the packaged files get the modes they are unpacked with: a stricter umask makes them root-only
cd "$(dirname "$0")/.."
NFPM_IMAGE="goreleaser/nfpm:v2.49.0"
out=dist; [ "${1:-}" = --out ] && out="$2"
out="$(cd "$out" && pwd)"
version="$(cat VERSION)"; tag="v$version"
repo="$(sed -n 's/^SAND_REPO="\${SAND_REPO:-\(.*\)}"$/\1/p' lib/core.sh)"
tarball="$out/sand-cli-$version.tar.gz"
[ -f "$tarball" ] || { echo "✗ $tarball missing: run scripts/dist.sh first" >&2; exit 1; }

# nFPM runs in a container on a private copy (SELinux-safe: only the copy is relabelled)
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
mkdir -p "$work/tree" "$work/out" "$work/packaging"
tar -xzf "$tarball" -C "$work/tree" --strip-components=1
chmod -R u+rwX,go+rX,go-w "$work/tree"   # everyone can read and run sand; only root changes it
cp -r packaging/install-info "$work/packaging/"
signing=""
if [ -n "${SAND_SIGNING_KEY:-}" ]; then cp "$SAND_SIGNING_KEY" "$work/signing.asc"; chmod 600 "$work/signing.asc"; signing=/build/signing.asc
else echo "! SAND_SIGNING_KEY not set: rpm and deb are built UNSIGNED" >&2; fi
# nFPM doesn't expand variables in every field: fill them in here (unsigned: drop the signature blocks)
sed -e "s#\${SAND_VERSION}#$version#g" -e "s#\${SAND_TREE}#/build/tree#g" -e "s#\${SAND_SIGNING_KEY}#$signing#g" \
  packaging/nfpm.yaml >"$work/packaging/nfpm.yaml"
if [ -z "$signing" ]; then
  awk '/^  signature:/ {skip=1; next} skip && /^    / {next} {skip=0; print}' "$work/packaging/nfpm.yaml" >"$work/packaging/nfpm.tmp"
  mv "$work/packaging/nfpm.tmp" "$work/packaging/nfpm.yaml"
fi

nfpm() { # packager target
  docker run --rm --network none -v "$work:/build:z" -w /build \
    -e NFPM_PASSPHRASE \
    "$NFPM_IMAGE" pkg --config packaging/nfpm.yaml --packager "$1" --target "/build/out/$2" >/dev/null
  cp "$work/out/$2" "$out/$2"
  echo "✓ $2"
}
nfpm rpm "sand-cli-$version-1.noarch.rpm"
nfpm deb "sand-cli_${version}_all.deb"
nfpm archlinux "sand-cli-$version-1-any.pkg.tar.zst"

# Homebrew formula
sha="$(sha256sum "$tarball" | cut -d' ' -f1)"
sed -e "s#@REPO@#$repo#g" -e "s#@URL@#https://github.com/$repo/releases/download/$tag/sand-cli-$version.tar.gz#" \
    -e "s#@SHA256@#$sha#" -e "s#@VERSION@#$version#" packaging/homebrew/sand-cli.rb.in >"$out/sand-cli.rb"
echo "✓ sand-cli.rb"

# Windows: installer + zip with the icon
sed -e "s#@TAG@#$tag#" -e "s#@REPO@#$repo#" packaging/windows/install.ps1 >"$out/install.ps1"
python3 -I - "$out" "$version" <<'PY'
import sys, zipfile, os
out, version = sys.argv[1], sys.argv[2]
name = os.path.join(out, f"sand-cli-{version}-windows.zip")
with zipfile.ZipFile(name, "w", zipfile.ZIP_DEFLATED) as z:
    z.write(os.path.join(out, "install.ps1"), "sand-cli/install.ps1")
    z.write("assets/sand.ico", "sand-cli/sand.ico")
    z.writestr("sand-cli/README.txt",
        "sand-cli for Windows\r\n\r\nsand runs inside WSL2. Right-click install.ps1 > Run with PowerShell,\r\n"
        "or in PowerShell: powershell -ExecutionPolicy Bypass -File install.ps1\r\n"
        "Needs WSL2 and Docker Desktop with WSL integration turned on.\r\n")
print(f"✓ {os.path.basename(name)}")
PY
# the public key, for rpm --import / pacman-key and manual checks
if [ -f keys/sand-release.asc ]; then cp keys/sand-release.asc "$out/sand-release.asc"; fi
scripts/sums.sh "$out"
echo "✓ SHA256SUMS updated"

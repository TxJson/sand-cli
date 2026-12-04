#!/usr/bin/env bash
# Pin the image's upstream tools to their latest releases: writes image/build/tools.lock with each
# download's URL and SHA-256 (from GitHub's asset digests), for x86_64 and aarch64.
# Review the diff before committing: the image build trusts exactly these files.
#   scripts/update-tools.sh
set -euo pipefail
cd "$(dirname "$0")/.."
out=image/build/tools.lock

# tool | GitHub repo | asset name pattern (VER = version without v) for x86_64 | for aarch64
TOOLS=(
  "mise|jdx/mise|mise-vVER-linux-x64-musl.tar.gz|mise-vVER-linux-arm64-musl.tar.gz"
  "zellij|zellij-org/zellij|zellij-x86_64-unknown-linux-musl.tar.gz|zellij-aarch64-unknown-linux-musl.tar.gz"
  "gum|charmbracelet/gum|gum_VER_Linux_x86_64.tar.gz|gum_VER_Linux_arm64.tar.gz"
  "starship|starship/starship|starship-x86_64-unknown-linux-musl.tar.gz|starship-aarch64-unknown-linux-musl.tar.gz"
  "gh|cli/cli|gh_VER_linux_amd64.tar.gz|gh_VER_linux_arm64.tar.gz"
)

release_json() { curl -fsS -H 'Accept: application/vnd.github+json' "https://api.github.com/repos/$1/releases/latest"; }

{
  echo "# Upstream tools in the sand image, pinned (image/build/tools.sh verifies every download)."
  echo "# Refresh with scripts/update-tools.sh, then review the diff."
  echo "# tool|arch|url|sha256"
  for row in "${TOOLS[@]}"; do
    IFS='|' read -r tool repo x64 arm <<<"$row"
    json="$(release_json "$repo")"
    for pair in "x86_64|$x64" "aarch64|$arm"; do
      arch="${pair%%|*}" pattern="${pair#*|}"
      python3 -I -c '
import json, sys
d = json.load(sys.stdin); tag = d["tag_name"]; ver = tag.lstrip("v")
name = sys.argv[1].replace("VER", ver)
a = [a for a in d["assets"] if a["name"] == name]
if not a or not (a[0].get("digest") or "").startswith("sha256:"):
    sys.exit(f"no asset {name} with a sha256 digest in {sys.argv[2]} {tag}")
url, digest = a[0]["browser_download_url"], a[0]["digest"][7:]
print("|".join([sys.argv[3], sys.argv[4], url, digest]))
' "$pattern" "$repo" "$tool" "$arch" <<<"$json"
    done
  done
} >"$out.tmp"
mv "$out.tmp" "$out"
echo "wrote $out"; git --no-pager diff --stat -- "$out" || true

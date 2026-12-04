#!/usr/bin/env bash
# sand-cli installer. Usage and options: see usage() below, or run it with --help.
set -euo pipefail

usage() { # kept in the script (not read from $0), so `curl … | bash -s -- --help` works too
  cat <<'USAGE'
sand-cli installer
  curl -fsSL https://github.com/TxJson/sand-cli/releases/latest/download/install.sh | bash
  curl -fsSL …/install.sh | bash -s -- --version v1.2.3

Options:
  --version vX.Y.Z   install that release instead of the latest
  --git              install a git clone of main instead (for contributors; updates with git pull)
  --main             install the unsigned development version from main (only when you mean it)
  --update           used by `sand self-update`: do nothing if already on the wanted version
  --force            reinstall even if already on the wanted version
  --uninstall        remove sand-cli (your containers and ~/.config/sand are kept)
Environment:
  SAND_INSTALL_DIR   where the code goes   (default ~/.local/share/sand-cli)
  SAND_BIN_DIR       where `sand` is linked (default ~/.local/bin)
  SAND_TARBALL       install from this local tarball (offline / tests; not verified)
  SAND_RELEASE_DIR   install from a folder holding a release's files (verified like a download)
  SAND_REPO          GitHub repository     (default TxJson/sand-cli)

Releases are verified before anything is installed: SHA256SUMS must carry a valid GPG
signature from the release key, and the tarball must match its checksum.
USAGE
}
# Kept compatible with bash 3.2 (macOS) on purpose.

REPO="${SAND_REPO:-TxJson/sand-cli}"
DEST="${SAND_INSTALL_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/sand-cli}"
BIN_DIR="${SAND_BIN_DIR:-$HOME/.local/bin}"

# Filled in by `make dist` from keys/sand-release.asc. Empty in a development checkout.
RELEASE_KEY="$(cat <<'SAND_RELEASE_KEY'
SAND_RELEASE_KEY
)"

# colour only on a terminal, and never with NO_COLOR set
c() { if [ -z "${NO_COLOR:-}" ] && [ -t "$1" ]; then printf '\033[%sm' "$2"; fi; }
say()  { printf '%s==>%s %s\n' "$(c 1 '1;34')" "$(c 1 0)" "$*"; }
ok()   { printf '%s✓%s %s\n' "$(c 1 '1;32')" "$(c 1 0)" "$*"; }
warn() { printf '%s!%s %s\n' "$(c 2 '1;33')" "$(c 2 0)" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "$(c 2 '1;31')" "$(c 2 0)" "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required${2:+ ($2)}"; }
sha256_of() { if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

want="latest" mode=install force=0 git=0 main=0
while [ $# -gt 0 ]; do
  case "$1" in
    --version) want="${2:?--version needs a value}"; shift ;;
    --version=*) want="${1#*=}" ;;
    --git) git=1 ;;
    --main) main=1 ;;
    --update) mode=update ;;
    --force) force=1 ;;
    --uninstall) mode=uninstall ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (see --help)" ;;
  esac
  shift
done

link_bin() {
  mkdir -p "$BIN_DIR"
  ln -sfn "$DEST/bin/sand" "$BIN_DIR/sand"
  ok "Installed: $BIN_DIR/sand → $DEST/bin/sand"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ;;
    *) warn "$BIN_DIR is not on your PATH. Add this to your shell's startup file (~/.bashrc, ~/.zshrc):"
       echo "    export PATH=\"$BIN_DIR:\$PATH\"" ;;
  esac
}

installed_version() { cat "$DEST/VERSION" 2>/dev/null || true; }

uninstall() {
  # never delete a folder this installer didn't create (e.g. a developer's own checkout)
  if [ -e "$DEST" ] && [ ! -f "$DEST/.install-info" ]; then
    die "$DEST was not installed by this installer (no .install-info): remove it yourself"
  fi
  if [ -L "$BIN_DIR/sand" ]; then
    case "$(readlink "$BIN_DIR/sand")" in "$DEST"/*) rm -f "$BIN_DIR/sand" ;; esac
  fi
  rm -rf "$DEST"
  ok "sand-cli removed. Your containers, their home volumes and ~/.config/sand were left alone."
  echo "   Remove those too with 'sand destroy' (before uninstalling) or 'docker ps -a --filter label=sand.name'."
}

# ───────────────────────────── git install ─────────────────────────────
install_git() {
  need git
  if [ -e "$DEST/.git" ]; then
    say "Updating the git checkout in $DEST"; git -C "$DEST" pull --ff-only
  else
    [ -e "$DEST" ] && die "$DEST exists and is not a git checkout. Run with --uninstall first."
    say "Cloning $REPO into $DEST"
    git clone "${SAND_GIT_URL:-https://github.com/$REPO.git}" "$DEST"
  fi
  printf 'method=git\n' >"$DEST/.install-info"
  link_bin
}

# ───────────────────────────── tarball install ─────────────────────────────
resolve_tag() { # latest -> vX.Y.Z. Stops when GitHub can't be reached or there is no release:
  # never falls back to unsigned code on its own (that takes --main)
  local url
  if [ "$want" != latest ]; then case "$want" in v*) echo "$want" ;; *) echo "v$want" ;; esac; return; fi
  url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest" 2>/dev/null)" \
    || die "Could not reach GitHub to find the latest release of $REPO. Check your connection and try again."
  case "$url" in
    */releases/tag/*) echo "${url##*/tag/}" ;;
    *) die "$REPO has no release yet. Install the unsigned development version on purpose with --main (or --git)." ;;
  esac
}

verify_release() { # dir: SHA256SUMS(.asc) + tarball already downloaded
  local d="$1" tarball="$2" gnupg expected here
  # an installed copy (used by `sand self-update`) carries the key next to itself
  here="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)"
  if [ -z "$(printf '%s' "$RELEASE_KEY" | tr -d '[:space:]')" ] && [ -f "$here/keys/sand-release.asc" ]; then
    RELEASE_KEY="$(cat "$here/keys/sand-release.asc")"
  fi
  [ -n "$(printf '%s' "$RELEASE_KEY" | tr -d '[:space:]')" ] \
    || die "This installer has no release key (it is a development copy). Use the install.sh attached to a release."
  need gpg "to verify the release signature; install gnupg"
  gnupg="$(mktemp -d)"; chmod 700 "$gnupg"
  printf '%s\n' "$RELEASE_KEY" | GNUPGHOME="$gnupg" gpg --batch --quiet --import 2>/dev/null
  if ! GNUPGHOME="$gnupg" gpg --batch --quiet --verify "$d/SHA256SUMS.asc" "$d/SHA256SUMS" 2>/dev/null; then
    rm -rf "$gnupg"; die "SHA256SUMS has no valid signature from the sand-cli release key. Nothing was installed."
  fi
  rm -rf "$gnupg"
  expected="$(awk -v f="$(basename "$tarball")" '$2==f || $2=="*"f {print $1}' "$d/SHA256SUMS")"
  [ -n "$expected" ] || die "$(basename "$tarball") is not listed in SHA256SUMS"
  [ "$(sha256_of "$tarball")" = "$expected" ] || die "Checksum mismatch for $(basename "$tarball"). Nothing was installed."
  ok "Signature and checksum verified"
}

install_tarball() {
  need tar
  local tag ver tarball method
  tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:-}"' EXIT
  if [ -n "${SAND_RELEASE_DIR:-}" ]; then
    tarball="$(ls "$SAND_RELEASE_DIR"/sand-cli-*.tar.gz 2>/dev/null | head -1)"
    [ -n "$tarball" ] || die "No sand-cli-*.tar.gz in $SAND_RELEASE_DIR"
    verify_release "$SAND_RELEASE_DIR" "$tarball"; method=tarball
  elif [ -n "${SAND_TARBALL:-}" ]; then
    [ -f "$SAND_TARBALL" ] || die "No such file: $SAND_TARBALL"
    warn "Installing from the local file $SAND_TARBALL (not verified)"
    tarball="$SAND_TARBALL"; method=local
  else
    need curl
    if [ $main = 1 ]; then
      warn "Installing the development version from main. It is unsigned and unverified."
      tarball="$tmp/main.tar.gz"; method=main
      curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/main" -o "$tarball" || die "Download failed"
    else
      tag="$(resolve_tag)" || exit 1
      ver="${tag#v}"
      if [ "$mode" = update ] && [ "$force" = 0 ] && [ "$(installed_version)" = "$ver" ] \
         && [ "$(sed -n 's/^method=//p' "$DEST/.install-info" 2>/dev/null)" = tarball ]; then
        ok "Already up to date (v$ver)"; exit 0
      fi
      say "Downloading sand-cli $tag"
      local base="https://github.com/$REPO/releases/download/$tag"
      tarball="$tmp/sand-cli-$ver.tar.gz"; method=tarball
      curl -fsSL "$base/sand-cli-$ver.tar.gz" -o "$tarball" || die "Download failed: $base/sand-cli-$ver.tar.gz"
      curl -fsSL "$base/SHA256SUMS" -o "$tmp/SHA256SUMS" || die "Download failed: SHA256SUMS"
      curl -fsSL "$base/SHA256SUMS.asc" -o "$tmp/SHA256SUMS.asc" || die "Download failed: SHA256SUMS.asc"
      verify_release "$tmp" "$tarball"
    fi
  fi

  # unpack next to the destination, then swap, so a failure never leaves a half-installed copy
  local new="$DEST.new.$$" old="$DEST.old.$$"
  mkdir -p "$(dirname "$DEST")"; rm -rf "$new"; mkdir -p "$new"
  tar -xzf "$tarball" -C "$new" --strip-components=1 || { rm -rf "$new"; die "Could not unpack the download"; }
  [ -x "$new/bin/sand" ] || { rm -rf "$new"; die "The download does not contain bin/sand"; }
  printf 'method=%s\n' "$method" >"$new/.install-info"
  if [ -e "$DEST/.git" ]; then rm -rf "$new"; die "$DEST is a git checkout: update it with git (or sand self-update)"; fi
  [ -e "$DEST" ] && mv "$DEST" "$old"
  mv "$new" "$DEST"
  rm -rf "$old"
  ok "sand-cli $(installed_version) installed in $DEST"
  link_bin
}

case "$mode" in
  uninstall) uninstall ;;
  *)
    if [ "${BASH_VERSINFO[0]:-0}" -lt 4 ]; then
      warn "sand itself needs bash 4 or newer (this shell is ${BASH_VERSION:-unknown}). On macOS: brew install bash"
    fi
    command -v docker >/dev/null 2>&1 || warn "Docker was not found. sand needs Docker (Docker Desktop, OrbStack or Docker Engine)."
    if [ $git = 1 ] || { [ "$mode" = update ] && [ -e "$DEST/.git" ]; }; then install_git; else install_tarball; fi
    [ "$mode" = update ] || echo "   Next: sand setup"
    ;;
esac

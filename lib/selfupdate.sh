# `sand self-update`: update sand-cli the same way it was installed.
# shellcheck shell=bash

install_method() { # git | tarball | main | local | rpm | deb | arch | brew | windows | unknown
  if [ -e "$ROOT/.git" ]; then echo git; return; fi   # -e: a worktree has a .git file
  local m; m="$(sed -n 's/^method=//p' "$ROOT/.install-info" 2>/dev/null)"
  echo "${m:-unknown}"
}

image_fingerprint() { (cd "$ROOT/image" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 cat 2>/dev/null) | sha256; }

latest_release_tag() { # -> vX.Y.Z (stops when GitHub can't be reached or there is no release)
  local url
  url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$SAND_REPO/releases/latest" 2>/dev/null)" \
    || die "Could not reach GitHub to find the latest release of $SAND_REPO. Check your connection and try again."
  case "$url" in */releases/tag/*) echo "${url##*/tag/}" ;; *) die "$SAND_REPO has no release yet" ;; esac
}

cmd_self_update() { # [version] [--force]
  local want="" force=() method before tag
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=(--force) ;;
      -*) usage_error "Unknown option: $1" ;;
      *) [ -z "$want" ] || usage_error "Only one version at a time"; want="$1" ;;
    esac
    shift
  done
  method="$(install_method)"; before="$(image_fingerprint)"
  info "sand $SAND_VERSION (installed via: $method)"
  case "$method" in
    git)
      [ -z "$want" ] || die "This is a git checkout: check out the version you want with git"
      git -C "$ROOT" pull --ff-only || die "git pull failed (local changes?). Update the checkout in $ROOT by hand."
      ;;
    tarball|main|local|unknown)
      local -a args=(--update "${force[@]}"); [ -n "$want" ] && args+=(--version "$want")
      SAND_INSTALL_DIR="$ROOT" bash "$ROOT/install.sh" "${args[@]}" || die "Update failed; the installed version was left as it was."
      ;;
    rpm|deb|arch)
      tag="$want"; [ -n "$tag" ] || tag="$(latest_release_tag)" || exit 1
      case "$tag" in v*) ;; *) tag="v$tag" ;; esac
      if [ "${tag#v}" = "$SAND_VERSION" ] && [ ${#force[@]} -eq 0 ]; then ok "Already up to date ($tag)"; return; fi
      update_package "$method" "$tag"
      ;;
    brew) die "Installed with Homebrew: run 'brew upgrade sand-cli'" ;;
    windows) die "Installed by the Windows installer: re-run it from PowerShell (see the README)" ;;
  esac
  if [ "$(image_fingerprint)" != "$before" ]; then
    warn "The container image recipe changed. Run 'sand rebuild -n <name>' for each container to use it (home is kept)."
  fi
}

update_package() { # rpm|deb|arch tag: download the release package, verify, install with the package manager
  local kind="$1" tag="$2" ver="${2#v}" tmp file url base
  base="https://github.com/$SAND_REPO/releases/download/$tag"
  case "$kind" in
    rpm)  file="sand-cli-$ver-1.noarch.rpm" ;;
    deb)  file="sand-cli_${ver}_all.deb" ;;
    arch) file="sand-cli-$ver-1-any.pkg.tar.zst" ;;
  esac
  tmp="$(mktemp -d)"; TMP_DIRS+=("$tmp")
  info "Downloading $file"
  for url in "$base/$file" "$base/SHA256SUMS" "$base/SHA256SUMS.asc"; do
    curl -fsSL "$url" -o "$tmp/$(basename "$url")" || die "Download failed: $url"
  done
  # verify with the release key that came with this installation
  command -v gpg >/dev/null || die "gpg is needed to verify the update: install gnupg, then try again. Nothing was installed."
  local gnupg; gnupg="$(mktemp -d)"; TMP_DIRS+=("$gnupg"); chmod 700 "$gnupg"
  [ -f "$ROOT/keys/sand-release.asc" ] || die "No release key in $ROOT/keys; reinstall from the release page"
  GNUPGHOME="$gnupg" gpg --batch --quiet --import "$ROOT/keys/sand-release.asc" 2>/dev/null
  GNUPGHOME="$gnupg" gpg --batch --quiet --verify "$tmp/SHA256SUMS.asc" "$tmp/SHA256SUMS" 2>/dev/null \
    || die "SHA256SUMS has no valid signature from the sand-cli release key. Nothing was installed."
  (cd "$tmp" && grep " $file\$" SHA256SUMS | sha256sum -c --quiet -) || die "Checksum mismatch for $file"
  ok "Signature and checksum verified"
  case "$kind" in
    rpm)  sudo dnf install -y "$tmp/$file" ;;
    deb)  sudo apt-get install -y "$tmp/$file" ;;
    arch) sudo pacman -U --noconfirm "$tmp/$file" ;;
  esac
}

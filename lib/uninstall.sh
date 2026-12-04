# `sand uninstall`: remove sand-cli the way it was installed.
# shellcheck shell=bash

bin_link_dir() { # the PATH directory whose `sand` points into $ROOT (default ~/.local/bin)
  local d target dirs
  IFS=: read -r -a dirs <<<"$PATH"
  for d in "${dirs[@]}"; do
    [ -L "$d/sand" ] || continue
    target="$(realpath_f "$d/sand" 2>/dev/null)" || continue
    case "$target" in "$ROOT"/*) echo "$d"; return 0 ;; esac
  done
  echo "$HOME/.local/bin"
}

purge_everything() { # every container, its volume/network/gateway, settings, secrets, ssh entries, images
  local n imgs
  for n in $(instances); do
    ( NAME="$n"; require_cfg; remove_instance_resources; ssh_client_remove; secrets_delete; rm -f "$(cfg_file)" ) \
      && ok "Destroyed '$n'" || warn "Could not fully remove '$n'"
  done
  imgs="$(docker image ls --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep '^sand:' || true)"
  # shellcheck disable=SC2086
  [ -z "$imgs" ] || { docker image rm $imgs >/dev/null 2>&1 || true; ok "Removed images: $(echo $imgs)"; }
  rm -rf "$CONFIG_DIR" "$(NAME=x; dirname "$(runtime_dir)")"
  ok "Removed settings ($CONFIG_DIR)"
}

help_uninstall() {
  echo "Removes sand-cli the way it was installed (installer, package manager, Homebrew or git clone)."
  echo "Containers, their home volumes and settings are kept unless you pass --purge, which deletes"
  echo "every sand container, volume, network, image, stored VPN credential and ssh entry as well."
}

cmd_uninstall() { # [--purge] [-y|--yes]
  local purge=0 yes=0 method what keep
  while [ $# -gt 0 ]; do
    case "$1" in
      --purge) purge=1 ;;
      -y|--yes) yes=1 ;;
      -*) usage_error "Unknown option: $1" ;;
      *) usage_error "Unexpected argument: $1" ;;
    esac
    shift
  done
  method="$(install_method)"
  # Only a copy sand installed itself (it has .install-info) is ever deleted. Anything else,
  # such as a developer's clone linked with make dev-install, only loses its `sand` link.
  if [ ! -f "$ROOT/.install-info" ]; then method=checkout; fi
  case "$method" in
    checkout) what="the 'sand' link to your checkout $ROOT (the checkout itself is kept)" ;;
    rpm|deb|arch|brew) what="the sand-cli package ($method)" ;;
    *) what="sand-cli from $ROOT" ;;
  esac
  keep="Your containers, their home volumes and settings are kept."
  if [ $purge = 1 ]; then
    keep="${C_ERR}Also deletes EVERY sand container ($(instances | paste -sd' ' -)), its home volume, settings,"
    keep+=" stored VPN credentials and sand images.${C_OFF}"
  fi
  info "This removes $what."
  echo "   $keep"
  if [ $yes = 0 ]; then
    is_tty || die "Refusing to uninstall without a terminal to confirm (pass --yes)"
    if [ $purge = 1 ]; then   # deletes every container's home: type it, like destroy
      local ans; IFS= read -r -p "Type 'purge' to delete everything listed above: " ans </dev/tty
      [ "$ans" = purge ] || die "Aborted: nothing changed"
    else
      ui_confirm "Uninstall sand-cli?" n || die "Aborted: nothing changed"
    fi
  fi

  [ $purge = 1 ] && purge_everything

  case "$method" in
    checkout)
      local d; d="$(bin_link_dir)"
      if [ -L "$d/sand" ]; then rm -f "$d/sand"; ok "Removed $d/sand"; else warn "No 'sand' link found on your PATH"; fi ;;
    rpm)  if command -v dnf >/dev/null; then sudo dnf remove sand-cli; else sudo rpm -e sand-cli; fi ;;
    deb)  sudo apt-get remove sand-cli ;;
    arch) sudo pacman -R sand-cli ;;
    brew) brew uninstall sand-cli ;;
    *)    SAND_INSTALL_DIR="$ROOT" SAND_BIN_DIR="$(bin_link_dir)" bash "$ROOT/install.sh" --uninstall ;;
  esac || die "Uninstall failed"
  if [ -n "${WSL_DISTRO_NAME:-}" ]; then
    echo "   On Windows, also remove the 'sand' command for PowerShell and cmd: install.ps1 -Uninstall"
  fi
}

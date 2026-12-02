# shellcheck shell=bash
# ───────────────────────────── VSCodium (desktop, over SSH) ─────────────────────────────
# Windows VSCodium (when running under WSL) uses Windows' ssh.exe and %USERPROFILE%\.ssh,
# so the key and host entry are written there. Elsewhere the normal ~/.ssh is used.
REMOTE_SSH_EXT="jeanp413.open-remote-ssh"

win_home() { # WSL only: Windows user profile as a WSL path
  [ -n "${WSL_DISTRO_NAME:-}" ] || return 1
  local p; p="$(cd /mnt/c 2>/dev/null && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')"
  [ -n "$p" ] && wslpath -u "$p"
}

codium_bin() { # prints the VSCodium launcher (Windows install preferred under WSL)
  local wh c
  if wh="$(win_home)"; then
    for c in "$wh/AppData/Local/Programs/VSCodium/bin/codium" "/mnt/c/Program Files/VSCodium/bin/codium"; do
      [ -x "$c" ] && { echo "$c"; return 0; }
    done
  fi
  command -v codium && return 0
  command -v flatpak >/dev/null && flatpak info com.vscodium.codium >/dev/null 2>&1 && { echo "flatpak run com.vscodium.codium"; return 0; }
  return 1
}

client_ssh_dir() { # where the editor's ssh client reads its config
  local wh
  if [[ "$(codium_bin 2>/dev/null)" == /mnt/* ]] && wh="$(win_home)"; then echo "$wh/.ssh"; else echo "$HOME/.ssh"; fi
}

ssh_alias() { echo "sand-$NAME"; }

ssh_block() {
  cat <<BLOCK
# >>> sand:$NAME (managed by sand, removed by 'sand destroy') >>>
Host $(ssh_alias)
  HostName 127.0.0.1
  Port $SSH_PORT
  User dev
  IdentityFile ~/.ssh/sand/${NAME}_ed25519
  IdentitiesOnly yes
  HostKeyAlias $(ssh_alias)
  UserKnownHostsFile ~/.ssh/sand/${NAME}_known_hosts
  StrictHostKeyChecking yes
# <<< sand:$NAME <<<
BLOCK
}

strip_ssh_block() { # file: remove this instance's managed block
  local f="$1"; [ -f "$f" ] || return 0
  awk -v s="# >>> sand:$NAME " -v e="# <<< sand:$NAME <<<" \
    'index($0,s)==1{skip=1; next} skip&&index($0,e)==1{skip=0; eat=1; next} skip{next} eat&&$0==""{eat=0; next} {eat=0; print}' "$f" >"$f.sand-tmp" && cat "$f.sand-tmp" >"$f" && rm -f "$f.sand-tmp"
}

codium_client_setup() {
  local dir key hostkey cfg
  dir="$(client_ssh_dir)"; key="$dir/sand/${NAME}_ed25519"; cfg="$dir/config"
  mkdir -p "$dir/sand"; chmod 700 "$dir" "$dir/sand" 2>/dev/null || true
  [ -f "$key" ] || ssh-keygen -q -t ed25519 -N '' -C "sand-$NAME" -f "$key"
  hostkey="$(docker exec -i -u dev "$(cname)" sand-sshd authorize <"$key.pub")" || die "Could not start the SSH server in '$NAME'"
  echo "$(ssh_alias) $hostkey" >"$dir/sand/${NAME}_known_hosts"
  # Managed block goes first so a later 'Host *' can't override it. One-time backup of the original.
  touch "$cfg"; [ -f "$cfg.sand-backup" ] || cp "$cfg" "$cfg.sand-backup"
  strip_ssh_block "$cfg"
  { ssh_block; echo; cat "$cfg"; } >"$cfg.sand-tmp" && cat "$cfg.sand-tmp" >"$cfg" && rm -f "$cfg.sand-tmp"
  ok "VSCodium: host '$(ssh_alias)' ready (ssh config: $cfg)"
}

codium_client_remove() {
  local dir; dir="$(client_ssh_dir 2>/dev/null)" || return 0
  strip_ssh_block "$dir/config"
  rm -f "$dir/sand/${NAME}_ed25519" "$dir/sand/${NAME}_ed25519.pub" "$dir/sand/${NAME}_known_hosts"
}

codium_run() { # args... run the VSCodium CLI (never via the WSL remote extension)
  local bin; bin="$(codium_bin)" || die "VSCodium not found. Install it from https://vscodium.com"
  if [[ "$bin" == /mnt/* ]]; then
    (cd /mnt/c && VSCODE_WSL_EXTENSION_ID=sand.none "$bin" "$@")
  else
    # shellcheck disable=SC2086
    $bin "$@"
  fi
}

cmd_code() { # [dir under ~, default work]
  resolve_name; require_cfg
  codium_on || die "VSCodium access is off for '$NAME'. Turn it on with: sand setup -n $NAME"
  ensure_running
  codium_client_setup >/dev/null
  if ! codium_run --list-extensions 2>/dev/null | tr -d '\r' | grep -qix "$REMOTE_SSH_EXT"; then
    info "Installing the Open Remote - SSH extension in VSCodium"
    codium_run --install-extension "$REMOTE_SSH_EXT" >/dev/null 2>&1 || die "Could not install $REMOTE_SSH_EXT"
  fi
  local dir="${1:-work}"; dir="${dir#/home/dev/}"; dir="${dir#/}"
  info "Opening VSCodium on $(ssh_alias):/home/dev/$dir"
  codium_run --folder-uri "vscode-remote://ssh-remote+$(ssh_alias)/home/dev/$dir" >/dev/null 2>&1 &
  disown || true
  echo "   First connection downloads the VSCodium server into the container (about a minute)."
}

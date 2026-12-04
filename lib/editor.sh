# shellcheck shell=bash
# ───────────────────────────── Editor access over SSH ─────────────────────────────
# With SSH access on, the container runs an SSH server (unprivileged, key only, 127.0.0.1) and
# your ssh config gets a `Host sand-<name>` entry. Any editor that connects over SSH can use it:
# VS Code, VSCodium, Cursor, Zed, JetBrains Gateway, or plain `ssh sand-<name>`.
# `sand code` opens one of the editors it knows directly.
# Under WSL the entry is written to both ~/.ssh and Windows' %USERPROFILE%\.ssh, so editors
# installed on either side find it.

# id | label | Remote-SSH extension to install ("" = built in) | open with
EDITORS=(
  "codium|VSCodium|jeanp413.open-remote-ssh|vscode"
  "code|VS Code|ms-vscode-remote.remote-ssh|vscode"
  "cursor|Cursor||vscode"
  "zed|Zed||zed"
)
editor_field() { local e; for e in "${EDITORS[@]}"; do [ "${e%%|*}" = "$1" ] && { cut -d'|' -f"$2" <<<"$e"; return 0; }; done; return 1; }
editor_ids() { local e; for e in "${EDITORS[@]}"; do echo "${e%%|*}"; done; }

win_home() { # WSL only: Windows user profile as a WSL path
  [ -n "${WSL_DISTRO_NAME:-}" ] || return 1
  local p; p="$(cd /mnt/c 2>/dev/null && cmd.exe /c 'echo %USERPROFILE%' 2>/dev/null | tr -d '\r')"
  [ -n "$p" ] && wslpath -u "$p"
}

editor_bin() { # id -> prints the launcher (Windows install preferred under WSL)
  local wh c
  if wh="$(win_home)"; then
    case "$1" in
      codium) set -- "$1" "$wh/AppData/Local/Programs/VSCodium/bin/codium" "/mnt/c/Program Files/VSCodium/bin/codium" ;;
      code)   set -- "$1" "$wh/AppData/Local/Programs/Microsoft VS Code/bin/code" "/mnt/c/Program Files/Microsoft VS Code/bin/code" ;;
      cursor) set -- "$1" "$wh/AppData/Local/Programs/cursor/resources/app/bin/cursor" ;;
      *)      set -- "$1" ;;
    esac
    for c in "${@:2}"; do [ -x "$c" ] && { echo "$c"; return 0; }; done
  fi
  case "$1" in
    codium) command -v codium && return 0
            command -v flatpak >/dev/null && flatpak info com.vscodium.codium >/dev/null 2>&1 && { echo "flatpak run com.vscodium.codium"; return 0; } ;;
    code)   command -v code && return 0
            command -v flatpak >/dev/null && flatpak info com.visualstudio.code >/dev/null 2>&1 && { echo "flatpak run com.visualstudio.code"; return 0; } ;;
    cursor) command -v cursor && return 0 ;;
    zed)    command -v zed || command -v zeditor && return 0
            command -v flatpak >/dev/null && flatpak info dev.zed.Zed >/dev/null 2>&1 && { echo "flatpak run dev.zed.Zed"; return 0; } ;;
  esac
  return 1
}

default_editor() { # SAND_EDITOR, else the first editor found
  local id
  if [ -n "${SAND_EDITOR:-}" ]; then echo "$SAND_EDITOR"; return 0; fi
  for id in $(editor_ids); do editor_bin "$id" >/dev/null 2>&1 && { echo "$id"; return 0; }; done
  return 1
}

ssh_client_dirs() { # every ssh config dir editors may read: ~/.ssh, plus Windows' under WSL
  local wh; echo "$HOME/.ssh"
  if wh="$(win_home 2>/dev/null)"; then echo "$wh/.ssh"; fi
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

ssh_config_writable() { # file -> 0 if sand may change it (read-only configs: home-manager, Nix, ...)
  if [ -e "$1" ]; then [ -w "$1" ] && [ -w "$(dirname "$1")" ]; else [ -w "$(dirname "$1")" ]; fi
}

replace_file() { # file <new content on stdin>: keeps the file itself (it may be a link), no temp file left behind
  local f="$1" tmp="$1.sand-tmp"
  if cat >"$tmp" && cat "$tmp" >"$f"; then rm -f "$tmp"; else rm -f "$tmp"; return 1; fi
}

strip_ssh_block() { # file: remove this instance's managed block
  local f="$1"; [ -f "$f" ] || return 0
  grep -qF "# >>> sand:$NAME " "$f" || return 0
  if ! ssh_config_writable "$f"; then
    warn "$f can't be changed by sand: remove the 'sand:$NAME' block from it yourself"
    return 0
  fi
  awk -v s="# >>> sand:$NAME " -v e="# <<< sand:$NAME <<<" \
    'index($0,s)==1{skip=1; next} skip&&index($0,e)==1{skip=0; eat=1; next} skip{next} eat&&$0==""{eat=0; next} {eat=0; print}' "$f" \
    | replace_file "$f" || warn "Could not update $f"
}

ssh_client_setup() { # key, pinned host key and config entry in every client ssh dir
  local dirs dir first key hostkey cfg
  mapfile -t dirs < <(ssh_client_dirs)
  first="${dirs[0]}"; key="$first/sand/${NAME}_ed25519"
  mkdir -p "$first/sand"; chmod 700 "$first" "$first/sand" 2>/dev/null || true
  [ -f "$key" ] || ssh-keygen -q -t ed25519 -N '' -C "sand-$NAME" -f "$key"
  hostkey="$(docker exec -i -u dev "$(cname)" sand-sshd authorize <"$key.pub")" || die "Could not start the SSH server in '$NAME'"
  for dir in "${dirs[@]}"; do
    mkdir -p "$dir/sand"; chmod 700 "$dir" "$dir/sand" 2>/dev/null || true
    if [ "$dir" != "$first" ]; then cp "$key" "$key.pub" "$dir/sand/"; fi
    echo "$(ssh_alias) $hostkey" >"$dir/sand/${NAME}_known_hosts"
    # Managed block goes first so a later 'Host *' can't override it. One-time backup of the original.
    cfg="$dir/config"
    if ! ssh_config_writable "$cfg"; then
      warn "$cfg can't be changed by sand (read-only). Add this at its top yourself:"
      ssh_block | sed 's/^/    /' >&2
      continue
    fi
    touch "$cfg"; [ -f "$cfg.sand-backup" ] || cp "$cfg" "$cfg.sand-backup"
    strip_ssh_block "$cfg"
    { ssh_block; echo; cat "$cfg"; } | replace_file "$cfg" || die "Could not write $cfg"
  done
  ok "SSH access: host '$(ssh_alias)' ready (ssh config: ${dirs[*]/%//config})"
}

ssh_client_remove() {
  local dir
  while IFS= read -r dir; do
    strip_ssh_block "$dir/config"
    rm -f "$dir/sand/${NAME}_ed25519" "$dir/sand/${NAME}_ed25519.pub" "$dir/sand/${NAME}_known_hosts"
  done < <(ssh_client_dirs 2>/dev/null)
}

editor_run() { # id args... run an editor's CLI (never via the WSL remote extension)
  local id="$1" bin; shift
  bin="$(editor_bin "$id")" || die "$(editor_field "$id" 2>/dev/null; true) not found on this computer"
  if [[ "$bin" == /mnt/* ]]; then
    (cd /mnt/c && VSCODE_WSL_EXTENSION_ID=sand.none "$bin" "$@")
  elif [[ "$bin" == "flatpak run "* ]]; then
    flatpak run "${bin#flatpak run }" "$@"
  else
    "$bin" "$@"
  fi
}

help_code() {
  echo "Opens an editor on this computer, connected to the container over SSH (default DIR: ~/work)."
  echo "  --editor E   one of: $(editor_ids | paste -sd' ' -)"
  echo "Default editor: \$SAND_EDITOR, else the first one installed."
  echo "Any other SSH-capable editor: connect to host sand-<name>."
}

cmd_code() { # [--editor ID] [dir under ~, default work]
  local id="" dir="" ext how
  while [ $# -gt 0 ]; do
    case "$1" in
      --editor|-e) [ -n "${2:-}" ] || usage_error "--editor needs a value"; id="$2"; shift ;;
      --editor=*) id="${1#*=}" ;;
      -*) usage_error "Unknown option: $1" ;;
      *) [ -z "$dir" ] || usage_error "Only one folder at a time"; dir="$1" ;;
    esac
    shift
  done
  resolve_name; require_cfg
  ssh_access_on || die "SSH access is off for '$NAME'. Turn it on with: sand setup -n $NAME"
  if [ -z "$id" ]; then
    id="$(default_editor)" || die "No supported editor found ($(editor_ids | paste -sd' ' -)). Install one, or connect any SSH-capable editor to host $(ssh_alias)."
  fi
  editor_field "$id" 1 >/dev/null || die "Unknown editor '$id' (choose from: $(editor_ids | paste -sd' ' -))"
  editor_bin "$id" >/dev/null || die "$(editor_field "$id" 2) is not installed on this computer"
  ensure_running
  ssh_client_setup >/dev/null
  dir="${dir:-work}"; dir="${dir#/home/dev/}"; dir="${dir#/}"
  ext="$(editor_field "$id" 3)"; how="$(editor_field "$id" 4)"
  if [ -n "$ext" ] && ! editor_run "$id" --list-extensions 2>/dev/null | tr -d '\r' | grep -qix "$ext"; then
    info "Installing the Remote - SSH extension ($ext) in $(editor_field "$id" 2)"
    editor_run "$id" --install-extension "$ext" >/dev/null 2>&1 || die "Could not install $ext"
  fi
  info "Opening $(editor_field "$id" 2) on $(ssh_alias):/home/dev/$dir"
  case "$how" in
    vscode) editor_run "$id" --folder-uri "vscode-remote://ssh-remote+$(ssh_alias)/home/dev/$dir" >/dev/null 2>&1 & ;;
    zed)    editor_run "$id" "ssh://$(ssh_alias)/home/dev/$dir" >/dev/null 2>&1 & ;;
  esac
  disown || true
  echo "   The first connection installs the editor's server inside the container (about a minute)."
}

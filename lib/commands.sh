# Everyday commands and help.
# shellcheck shell=bash

tty_flags() { if is_tty; then echo -it; else echo -i; fi; }

cmd_up()   { resolve_name; lock_instance; require_cfg; bring_up; finish_up; cmd_ports; }
cmd_down() {
  resolve_name; lock_instance; require_cfg
  local was=0
  if running; then docker stop -t 3 "$(cname)" >/dev/null; was=1; fi
  if gw_running; then docker stop -t 3 "$(gname)" >/dev/null 2>&1 || true; was=1; fi
  runtime_secrets_clear
  if [ $was = 1 ]; then ok "Stopped $(cname)"; else ok "'$NAME' was not running"; fi
}
# shell, tui and exec end with the status of what ran inside: that is the user's, not a sand failure
cmd_shell() { resolve_name; ensure_running; docker exec "$(tty_flags)" -e TERM -e COLORTERM -u dev -w /home/dev/work "$(cname)" bash || exit $?; }
cmd_tui()   { resolve_name; ensure_running; docker exec -it -e TERM -e COLORTERM -u dev -w /home/dev/work "$(cname)" zellij attach --create sand || exit $?; }
cmd_exec()  {
  [ "${1:-}" = -- ] && shift
  [ $# -gt 0 ] || usage_error "Missing the command to run"
  resolve_name; ensure_running; docker exec "$(tty_flags)" -u dev -w /home/dev/work "$(cname)" "$@" || exit $?
}

cmd_ports() {
  resolve_name; require_cfg
  local t h c
  echo "Published ports for '$NAME' (localhost only; servers must listen on 0.0.0.0 inside):" >&2
  for t in $PORTS; do
    h="$(host_part "$t")"; c="$(ctr_part "$t")"
    if [ "$h" = "$c" ]; then echo "  http://localhost:$h"; else echo "  http://localhost:$h  → container :$c"; fi
  done
}

help_list() {
  echo "  --json   one JSON object per container: name, image, network, vpn, status, agents, ports"
  echo "           (a container whose settings can't be read has name and error)"
  echo "  -q       names only, one per line"
}

json_str() { # string -> JSON string literal
  local s="$1"
  s="${s//\\/\\\\}"; s="${s//\"/\\\"}"; s="${s//$'\n'/\\n}"; s="${s//$'\t'/\\t}"; s="${s//[[:cntrl:]]/}"
  printf '"%s"' "$s"
}
json_list() { # words -> JSON array of strings
  local w out="" ; for w in $1; do out+="${out:+,}$(json_str "$w")"; done; printf '[%s]' "$out"
}

cmd_list() { # [--json | -q]
  local format=table n i w
  while [ $# -gt 0 ]; do
    case "$1" in
      --json) format=json ;;
      -q|--quiet) format=names ;;
      -*) usage_error "Unknown option: $1" ;;
      *) usage_error "Unexpected argument: $1" ;;
    esac
    shift
  done
  if [ $format = names ]; then instances; return 0; fi

  local -a rows=() json=()
  rows+=("NAME|IMAGE|NET|VPN|STATUS|AGENTS|PORTS")
  for n in $(instances); do
    NAME="$n"; cfg_defaults
    if ! parse_cfg "$(cfg_file)"; then
      rows+=("$n|(damaged settings: $CFG_ERROR)|||||")
      json+=("{\"name\":$(json_str "$n"),\"error\":$(json_str "damaged settings: $CFG_ERROR")}")
      continue
    fi
    ctr_state "$(cname)"
    rows+=("$n|$BASE_IMAGE|$NET|${VPN:-NONE}|$CTR_STATE|${AGENTS:--}|$PORTS")
    local vpn=null; [ -z "$VPN" ] || vpn="$(json_str "$VPN")"
    json+=("$(printf '{"name":%s,"image":%s,"network":%s,"vpn":%s,"status":%s,"agents":%s,"ports":%s}' \
      "$(json_str "$n")" "$(json_str "$BASE_IMAGE")" "$(json_str "$NET")" "$vpn" \
      "$(json_str "$CTR_STATE")" "$(json_list "$AGENTS")" "$(json_list "$PORTS")")")
  done

  if [ $format = json ]; then
    printf '['; for i in "${!json[@]}"; do [ "$i" = 0 ] || printf ','; printf '\n  %s' "${json[i]}"; done
    [ ${#json[@]} = 0 ] && echo ']' || printf '\n]\n'
    return 0
  fi
  # a table whose columns fit what is in them (the last one isn't padded)
  local -a width=(0 0 0 0 0 0 0) col
  local row
  for row in "${rows[@]}"; do
    IFS='|' read -r -a col <<<"$row"
    for i in 0 1 2 3 4 5; do w="${col[i]:-}"; [ ${#w} -le "${width[i]}" ] || width[i]=${#w}; done
  done
  for row in "${rows[@]}"; do
    IFS='|' read -r -a col <<<"$row"
    for i in 0 1 2 3 4 5; do printf '%-*s  ' "${width[i]}" "${col[i]:-}"; done
    printf '%s\n' "${col[6]:-}"
  done
}

cp_in() { # src dest(relative to ~)
  local src="${1/#\~/$HOME}" dest="${2:-work}" base
  [ -e "$src" ] || die "No such file: $src"
  local real; real="$(realpath_f "$src")"; base="$(basename "$real")"
  dexec mkdir -p "/home/dev/$dest"
  docker cp "$real" "$(cname):/home/dev/$dest/" >/dev/null
  docker exec -u root "$(cname)" chown -R dev:dev "/home/dev/$dest/$base"
  ok "Copied $src → ~/$dest/$base"
}
cmd_cp_in() {
  positional 1 2 "$@"
  local src="${ARGS[0]/#\~/$HOME}"
  [ -e "$src" ] || die "No such file or folder: $src"   # before starting anything
  resolve_name; ensure_running; cp_in "$src" "${ARGS[1]:-work}"
}
cmd_cp_out() {
  positional 1 2 "$@"
  resolve_name; ensure_running
  local src="${ARGS[0]}" dest="${ARGS[1]:-.}"; [[ "$src" = /* ]] || src="/home/dev/$src"
  docker cp "$(cname):$src" "$dest"; ok "Copied $src → $dest"
}

cmd_firewall() { resolve_name; lock_instance; require_cfg; running || die "Container is not running"; finish_up; }

cmd_update() {
  resolve_name; lock_instance; ensure_running
  if [ "$NET" = strict ]; then
    warn "The strict firewall is relaxed to 'nolan' while agents and tools update (anything running inside can use it too)"
    relax_firewall
  fi
  dexec bash -lc 'sand-agent update && mise upgrade' \
    || die "Updating agents and tools failed (see above). Try again, or look inside with: sand shell -n $NAME, then sand-agent update"
  finish_up
}

help_rebuild() {
  echo "  --image IMG   switch to another base image first"
  echo "  -y, --yes     don't ask before dropping an imported system snapshot"
  echo "A container imported with a system snapshot loses the snapshot's system-level changes"
  echo "(packages installed with sudo); its home is kept."
}

cmd_rebuild() { # [--image IMAGE] [-y]: fresh image + recreate container, home volume kept
  local image="" yes=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --image) [ -n "${2:-}" ] || usage_error "--image needs a value"; image="$2"; shift ;;
      --image=*) image="${1#*=}"; [ -n "$image" ] || usage_error "--image needs a value" ;;
      -y|--yes) yes=1 ;;
      -*) usage_error "Unknown option: $1" ;;
      *) usage_error "Unexpected argument: $1" ;;
    esac
    shift
  done
  resolve_name; lock_instance; require_cfg
  if [ -n "$IMAGE" ]; then   # an imported system snapshot: rebuilding drops what was installed with sudo
    warn "'$NAME' runs the imported system snapshot $IMAGE: a rebuild drops its system-level changes (home is kept)"
    if [ $yes = 0 ]; then
      is_tty || die "Refusing to drop the snapshot without a terminal to confirm (pass --yes)"
      ui_confirm "Drop the snapshot and rebuild from $BASE_IMAGE?" n || die "Aborted: nothing changed"
    fi
  fi
  if [ -n "$image" ]; then
    BASE_IMAGE="$image"; resolve_family || die "Pick another image"
  fi
  IMAGE=""; save_cfg
  build_image --fresh; use_vpn && docker pull -q "$GLUETUN_IMAGE" >/dev/null; bring_up; finish_up
}

confirm_name() { # verb message [--yes]
  [ "${3:-}" = --yes ] && return 0
  is_tty || die "Refusing to $1 without a terminal to confirm (pass --yes to skip the question)"
  local ans; IFS= read -r -p "$(printf '%s%s%s Type the container name (%s) to confirm: ' "$C_ERR" "$2" "$C_OFF" "$NAME")" ans
  [ "$ans" = "$NAME" ] || die "Aborted"
}
yes_flag() { # args -> sets YES=--yes when -y/--yes is given; anything else is a usage error
  YES=""
  while [ $# -gt 0 ]; do
    case "$1" in -y|--yes) YES=--yes ;; -*) usage_error "Unknown option: $1" ;; *) usage_error "Unexpected argument: $1" ;; esac
    shift
  done
}

cmd_wipe() {
  local y; yes_flag "$@"; y="$YES"
  resolve_name; lock_instance; require_cfg
  confirm_name wipe "This DELETES everything inside '$NAME' (home, files, logins) and rebuilds it from scratch." "$y"
  remove_instance_resources; ok "Wiped container, home volume and network"
  IMAGE=""; save_cfg
  build_image --fresh; use_vpn && docker pull -q "$GLUETUN_IMAGE" >/dev/null
  bring_up
  info "Reinstalling agents: ${AGENTS:-(none)}"
  # shellcheck disable=SC2086
  dexec bash -lc "sand-agent sync $AGENTS" || warn "Some agents failed to install"
  finish_up
  ok "Recreated '$NAME' with its saved settings. Run 'sand setup -n $NAME' to re-import profiles or change options."
}

cmd_destroy() {
  local y; yes_flag "$@"; y="$YES"
  resolve_name; lock_instance; require_cfg
  confirm_name destroy "This permanently DELETES '$NAME': container, home volume, its settings and stored VPN credentials." "$y"
  remove_instance_resources; ssh_client_remove; secrets_delete; rm -f "$(cfg_file)"
  rmdir "$(runtime_dir)" 2>/dev/null || true
  ok "Destroyed '$NAME'"
}

cmd_build() { # [distro id | image] [--fresh]
  local target="" fresh=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --fresh) fresh=--fresh ;;
      -*) usage_error "Unknown option: $1" ;;
      *) [ -z "$target" ] || usage_error "Only one distro or image at a time"; target="$1" ;;
    esac
    shift
  done
  if [ -z "$target" ]; then resolve_name; require_cfg
  else
    IMAGE=""
    local repo; repo="$(distro_field "$target" 3)"
    if [ -n "$repo" ]; then read -r BASE_IMAGE _ <<<"$(distro_field "$target" 4)"; BASE_IMAGE="$repo:$BASE_IMAGE"; FAMILY="$(distro_field "$target" 5)"
    else BASE_IMAGE="$target"; resolve_family || die "Pick another image"; fi
  fi
  build_image "$fresh"
}

cmd_version() { echo "sand $SAND_VERSION"; }

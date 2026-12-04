# Everyday commands and help.
# shellcheck shell=bash

tty_flags() { if is_tty; then echo -it; else echo -i; fi; }

cmd_up()   { resolve_name; require_cfg; bring_up; finish_up; cmd_ports; }
cmd_down() {
  resolve_name; require_cfg
  if exists; then docker stop -t 3 "$(cname)" >/dev/null; fi
  docker stop -t 3 "$(gname)" >/dev/null 2>&1 || true
  runtime_secrets_clear
  ok "Stopped $(cname)"
}
cmd_shell() { resolve_name; ensure_running; docker exec "$(tty_flags)" -e TERM -e COLORTERM -u dev -w /home/dev/work "$(cname)" bash; }
cmd_tui()   { resolve_name; ensure_running; docker exec -it -e TERM -e COLORTERM -u dev -w /home/dev/work "$(cname)" zellij attach --create sand; }
cmd_exec()  {
  [ "${1:-}" = -- ] && shift
  [ $# -gt 0 ] || die "usage: sand exec [-n NAME] [--] <command> [args...]"
  resolve_name; ensure_running; docker exec "$(tty_flags)" -u dev -w /home/dev/work "$(cname)" "$@"
}
cmd_logs()  { resolve_name; docker logs -f "$(cname)"; }

cmd_ports() {
  resolve_name; load_cfg
  local t h c
  echo "Published ports for '$NAME' (localhost only; servers must listen on 0.0.0.0 inside):"
  for t in $PORTS; do
    h="$(host_part "$t")"; c="$(ctr_part "$t")"
    if [ "$h" = "$c" ]; then echo "  http://localhost:$h"; else echo "  http://localhost:$h  → container :$c"; fi
  done
}

cmd_list() {
  local n fmt='%-16s %-22s %-7s %-10s %-9s %-24s %s\n'
  # shellcheck disable=SC2059
  printf "$fmt" NAME IMAGE NET VPN STATUS AGENTS PORTS
  for n in $(instances); do
    NAME="$n"; cfg_defaults
    if ! parse_cfg "$(cfg_file)"; then
      # shellcheck disable=SC2059
      printf "$fmt" "$n" "(damaged settings: $CFG_ERROR)" "" "" "" "" ""
      continue
    fi
    # shellcheck disable=SC2059
    printf "$fmt" "$n" "$BASE_IMAGE" "$NET" "${VPN:-NONE}" "$(ctr_state "$(cname)")" "${AGENTS:--}" "$PORTS"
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
  [ -n "${1:-}" ] || die "usage: sand cp-in <host path> [dir under ~, default work] [-n NAME]"
  resolve_name; ensure_running; cp_in "$1" "${2:-work}"
}
cmd_cp_out() {
  [ -n "${1:-}" ] || die "usage: sand cp-out <path under ~ in the container> [host dir, default .] [-n NAME]"
  resolve_name; ensure_running
  local src="$1"; [[ "$src" = /* ]] || src="/home/dev/$src"
  docker cp "$(cname):$src" "${2:-.}"; ok "Copied $src → ${2:-.}"
}

cmd_firewall() { resolve_name; require_cfg; running || die "Container is not running"; finish_up; }

cmd_update() {
  resolve_name; ensure_running
  if [ "$NET" = strict ]; then
    warn "The strict firewall is relaxed to 'nolan' while agents and tools update (anything running inside can use it too)"
    relax_firewall
  fi
  dexec bash -lc 'sand-agent update; mise upgrade'
  finish_up
}

cmd_rebuild() { # [--image IMAGE]: fresh image + recreate container, home volume kept
  resolve_name; require_cfg
  if [ "${1:-}" = --image ]; then
    [ -n "${2:-}" ] || die "--image needs a value"
    BASE_IMAGE="$2"; resolve_family || die "Pick another image"; IMAGE=""; save_cfg
  fi
  [ -n "$IMAGE" ] && { warn "Leaving snapshot image $IMAGE; system-level changes from it are dropped (home is kept)"; IMAGE=""; save_cfg; }
  build_image --fresh; use_vpn && docker pull -q "$GLUETUN_IMAGE" >/dev/null; bring_up; finish_up
}

confirm_name() { # verb message [--yes]
  [ "${3:-}" = --yes ] && return 0
  is_tty || die "Refusing to $1 without a terminal to confirm (pass --yes to skip the question)"
  local ans; IFS= read -r -p "$(printf '\e[1;31m%s\e[0m Type the container name (%s) to confirm: ' "$2" "$NAME")" ans
  [ "$ans" = "$NAME" ] || die "Aborted"
}
yes_flag() { case "${1:-}" in -y|--yes) echo --yes ;; "") ;; *) die "Unknown option: $1" ;; esac; }

cmd_wipe() {
  local y; y="$(yes_flag "${1:-}")"
  resolve_name; require_cfg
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
  local y; y="$(yes_flag "${1:-}")"
  resolve_name; require_cfg
  confirm_name destroy "This permanently DELETES '$NAME': container, home volume, its settings and stored VPN credentials." "$y"
  remove_instance_resources; ssh_client_remove; secrets_delete; rm -f "$(cfg_file)"
  rmdir "$(runtime_dir)" 2>/dev/null || true
  ok "Destroyed '$NAME'"
}

cmd_build() { # [distro id | image] [--fresh]
  local target="" fresh=""
  while [ $# -gt 0 ]; do
    case "$1" in --fresh) fresh=--fresh ;; -*) die "Unknown option: $1" ;; *) target="$1" ;; esac; shift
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

cmd_help() {
  local b=$'\e[1m' d=$'\e[2m' r=$'\e[0m'
  if ! [ -t 1 ] || [ -n "${NO_COLOR:-}" ]; then b="" d="" r=""; fi
  cat <<EOF
${b}sand${r} $SAND_VERSION: one isolated container per project for AI coding agents

${b}usage:${r} sand <command> [-n NAME] [args]     ${d}(-n can be left out when only one container exists)${r}

${b}Containers${r}
  setup [--image IMG]        create or reconfigure a container (interactive)
  list                       show all containers
  up / down                  start (VPN → container → firewall) / stop
  rebuild [--image IMG]      rebuild the image from scratch, recreate the container, keep home
  wipe [-y]                  DELETE everything in the container and recreate it fresh
  destroy [-y]               DELETE the container, its home, settings and VPN credentials

${b}Use${r}
  tui                        zellij dashboard (agent launcher, shell, monitor)
  shell                      plain bash shell inside
  exec [--] CMD...           run a command inside
  code [--editor E] [DIR]    open VS Code, VSCodium, Cursor or Zed connected over SSH (default ~/work)
  ports                      browser URLs for published ports
  cp-in SRC [DEST]           copy host → container (DEST under ~, default work)
  cp-out SRC [DEST]          copy container → host (DEST default .)
  logs                       follow the container's logs

${b}Network & VPN${r}
  firewall                   re-apply the firewall (refreshes strict allowlist IPs)
  vpn                        VPN status, exit location, where credentials are stored
  vpn-test [HOST...]         ping/DNS/HTTPS through the tunnel (alias: vpn-ping)
  vpn-logs                   follow the VPN gateway's logs

${b}Agents & tools${r}
  update                     update agents and mise tools

${b}Backup${r}
  export [FILE]              save a container (settings, home, system, VPN) as a bundle
  import FILE                recreate a container from a bundle (e.g. on another computer)

${b}Images${r}
  build [DISTRO|IMAGE] [--fresh]   pre-build an image (distro ids: $(distro_rows | cut -d'|' -f1 | paste -sd' ' -))

${b}This tool${r}
  version                    print the version
  self-update [VER] [--force]   update sand-cli the way it was installed (release, git, package)
  uninstall [--purge] [--yes]   remove sand-cli (--purge: also every container, image and setting)
  help                       this help

${d}Settings: $CONFIG_DIR · strict allowlist: $(allowlist_file)${r}
EOF
}

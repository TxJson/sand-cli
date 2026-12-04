# `sand setup`: create or reconfigure a container.
#   cmd_setup         options, then the steps below in order
#   setup_pick_name   which container (asks when -n wasn't given)
#   setup_ask         the questions; fills the settings and SETUP_* below
#   setup_summary     what will happen, and a last confirmation
#   setup_apply       save, build, start, copy, install, firewall
# shellcheck shell=bash

# What setup_ask decided beyond the settings themselves (used by setup_summary and setup_apply)
SETUP_PROJECT=""      # host folder to copy into ~/work
SETUP_PNAMES=()       # profiles found on this machine: names...
SETUP_PPATHS=()       # ...and their paths under ~ (space-separated)
SETUP_MIGRATE=()      # indexes into SETUP_PNAMES to copy into the container
SETUP_DELETE=()       # indexes to delete on this machine after a verified copy

help_setup() {
  cat <<'EOF'
  --image IMAGE               base image, e.g. fedora:44 or ghcr.io/me/dev:1.0 (skips the OS questions)
  --defaults                  no questions: use saved values, or defaults for a new container
  --insecure-plain-secrets    store VPN credentials in an unencrypted file (not recommended)
EOF
}

cmd_setup() {
  local interactive=1 image_arg="" plain_secrets=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --defaults) interactive=0 ;;
      --image) image_arg="${2:-}"; [ -n "$image_arg" ] || usage_error "--image needs a value"; shift ;;
      --image=*) image_arg="${1#*=}" ;;
      --insecure-plain-secrets) plain_secrets=1 ;;
      -*) usage_error "Unknown option: $1" ;;
      *) usage_error "Unexpected argument: $1" ;;
    esac
    shift
  done
  [ $interactive = 0 ] || is_tty || die "setup is interactive; run it in a terminal (or use --defaults)"
  SETUP_INTERACTIVE=$interactive

  setup_pick_name "$interactive"
  lock_instance
  load_cfg
  [ -n "$PORTS" ] || PORTS="$(suggest_ports)"

  if [ -n "$image_arg" ]; then
    BASE_IMAGE="$image_arg"
    resolve_family || die "Pick another image"
  elif [ $interactive = 0 ] && [ "$CONFIGURED" = 0 ]; then
    FAMILY="$(distro_field "$(distro_for_repo "$(image_repo "$BASE_IMAGE")")" 5)"
    FAMILY="${FAMILY:-apt}"
  fi

  if [ $interactive = 1 ]; then setup_ask "$image_arg"; fi

  # Where VPN credentials go
  if use_vpn && [ "$VPN_SECRETS_CHANGED" = 1 ]; then
    if [ $plain_secrets = 1 ]; then
      SECRET_STORE=plain
      warn "VPN credentials will be stored UNENCRYPTED in $SECRETS_DIR"
    else
      SECRET_STORE="$(choose_secret_backend)"
    fi
  fi
  if use_vpn && [ -z "$SECRET_KEYS" ] && [ "$VPN_SECRETS_CHANGED" = 0 ]; then
    die "VPN '$VPN' has no stored credentials. Run 'sand setup -n $NAME' in a terminal to enter them."
  fi

  if [ $interactive = 1 ]; then
    setup_summary
    ui_confirm "Apply?" y || die "Aborted: nothing changed"
  fi
  setup_apply
}

setup_pick_name() { # interactive: sets NAME (new or existing container) unless -n gave one
  if [ -z "${NAME:-}" ] && [ "$1" = 1 ]; then
    local -a list opts
    mapfile -t list < <(instances)
    opts=("+ New container" "${list[@]}")
    if [ ${#list[@]} -gt 0 ]; then ui_select "Create or reconfigure?" 0 "${opts[@]}"; else UI_INDEX=0; fi
    if [ "$UI_INDEX" = 0 ]; then
      while true; do
        ui_input "Name for the new container (e.g. your project name)" "$([ ${#list[@]} = 0 ] && echo main)"
        NAME="$UI_VALUE"
        valid_name "$NAME" && [ ! -f "$(cfg_file)" ] && break
        warn "Use a-z, 0-9, . _ - and a name not already taken"
      done
    else
      NAME="${list[$((UI_INDEX - 1))]}"
    fi
  fi
  NAME="${NAME:-main}"
  valid_name "$NAME" || die "Invalid name '$NAME'"
}

setup_ask() { # image_arg: every question, with the current values preselected
  local i
  # preselect what is actually installed (agents may have been changed with `ai`)
  if running; then AGENTS="$(dexec sand-agent list | xargs)"; fi
  printf '\n%sConfiguring container %s%s%s\n' "$(_ui_c 1)" "$NAME" "$(_ui_c 0)" \
    "$([ "$CONFIGURED" = 1 ] && echo ' (existing: current values preselected)')" >/dev/tty

  local old_image="$BASE_IMAGE"
  [ -n "$1" ] || pick_base_image
  if [ -n "$IMAGE" ] && [ "$BASE_IMAGE" != "$old_image" ]; then
    warn "Base image changed: the imported system snapshot will be replaced by a fresh $BASE_IMAGE image (home is kept)"
    IMAGE=""
  fi

  local -a opts=(); local def=0
  for i in "${!NETS[@]}"; do
    opts+=("$(printf '%-7s %s' "${NETS[i]}" "${NET_DESC[${NETS[i]}]}")")
    [ "${NETS[i]}" = "$NET" ] && def=$i
  done
  ui_select "Network access" "$def" "${opts[@]}"
  NET="${NETS[$UI_INDEX]}"

  setup_vpn

  if gpu_available; then
    ui_select "NVIDIA GPU passthrough" "$([ "$GPU" = yes ] && echo 1 || echo 0)" "no" "yes"
    GPU="$([ "$UI_INDEX" = 1 ] && echo yes || echo no)"
  else
    GPU=no
    warn "No NVIDIA container runtime detected: GPU option unavailable"
  fi

  ui_select "sudo inside the container" "$([ "$SUDO" = yes ] && echo 0 || echo 1)" \
    "yes  (agents can install system packages)" "no   (stricter: no privilege escalation)"
  SUDO="$([ "$UI_INDEX" = 0 ] && echo yes || echo no)"

  ask_agents
  ask_ssh_access
  ask_limits

  ui_input "Copy a project folder into ~/work? (host path, empty = skip)" ""
  SETUP_PROJECT="${UI_VALUE/#\~/$HOME}"
  if [ -n "$SETUP_PROJECT" ] && [ ! -e "$SETUP_PROJECT" ]; then
    warn "Not found: $SETUP_PROJECT (skipping)"
    SETUP_PROJECT=""
  fi

  ask_profiles
}

ask_agents() {
  local -a names descs labels=() pre=()
  local i
  mapfile -t names < <(agent_catalog | cut -f1)
  mapfile -t descs < <(agent_catalog | cut -f2)
  for i in "${!names[@]}"; do
    labels+=("$(printf '%-9s %s' "${names[i]}" "${descs[i]}")")
    if [[ " $AGENTS " == *" ${names[i]} "* ]]; then pre+=(1); else pre+=(0); fi
  done
  [ "$FAMILY" != apk ] || warn "Alpine is experimental: agents that ship glibc-only programs may not run."
  ui_multi "AI agents to install (unticking removes an installed agent)" "${pre[*]}" "${labels[@]}"
  AGENTS=""
  for i in "${!names[@]}"; do
    [ "${UI_CHECKED[i]}" = 1 ] && AGENTS+="${names[i]} "
  done
  AGENTS="${AGENTS% }"
}

ask_ssh_access() {
  local note="no supported editor found on this computer yet" id
  if id="$(default_editor 2>/dev/null)"; then note="'sand code' opens $(editor_field "$id" 2)"; fi
  ui_select "Editor access over SSH: VS Code, VSCodium, Cursor, Zed, JetBrains... ($note)" \
    "$([ "$SSH_ACCESS" = yes ] && echo 1 || echo 0)" "no" "yes"
  if [ "$UI_INDEX" = 1 ]; then
    SSH_ACCESS=yes
    [ -n "$SSH_PORT" ] || SSH_PORT="$(suggest_ssh_port)"
  else
    SSH_ACCESS=no
  fi
}

ask_limits() { # published ports, CPU and memory: asked again until they make sense
  local ncpu
  while true; do
    ui_input "Ports to publish on localhost (N, A-B, or host:container)" "$PORTS"
    valid_ports "$UI_VALUE" && { PORTS="$UI_VALUE"; break; }
    warn "Use space-separated N, A-B or host:container entries (e.g. 3000 5173 3100-3110:3000-3010)"
  done
  ncpu="$(docker_cpus)"
  while true; do
    ui_input "CPU limit (cores, empty = no limit${ncpu:+; Docker has $ncpu})" "$CPUS"
    [[ "$UI_VALUE" =~ ^([0-9]+(\.[0-9]+)?)?$ ]] && { CPUS="$UI_VALUE"; break; }
    warn "Use a number of cores, e.g. 4 or 1.5"
  done
  if [ -n "$ncpu" ] && [ -n "$CPUS" ] && awk -v c="$CPUS" -v n="$ncpu" 'BEGIN{exit !(c > n)}'; then
    warn "Docker only has $ncpu CPUs here: the container gets $ncpu (the setting $CPUS applies where there are more)"
  fi
  while true; do
    ui_input "Memory limit (e.g. 8g, empty = no limit)" "$MEMORY"
    [[ "$UI_VALUE" =~ ^([0-9]+(\.[0-9]+)?[bkmgBKMG]?)?$ ]] && { MEMORY="$UI_VALUE"; break; }
    warn "Use a size such as 8g or 512m"
  done
}

ask_profiles() { # logins found on this machine: which to copy in, and which to delete here afterwards
  local -a labels=() pre=() dl=() dz=()
  local entry n l paths present size i ans
  SETUP_PNAMES=() SETUP_PPATHS=() SETUP_MIGRATE=() SETUP_DELETE=()
  for entry in "${PROFILES[@]}"; do
    IFS='|' read -r n l paths <<<"$entry"
    present="$(profile_paths_present "$paths" | xargs)"
    [ -n "$present" ] || continue
    # shellcheck disable=SC2086 # several paths
    size="$(cd "$HOME" && du -csh $present 2>/dev/null | tail -1 | cut -f1)"
    SETUP_PNAMES+=("$n")
    SETUP_PPATHS+=("$present")
    labels+=("$(printf '%-20s ~/%s  (%s)' "$l" "${present// /, ~/}" "$size")")
    if [[ " $AGENTS " == *" $n "* ]]; then pre+=(1); else pre+=(0); fi
  done
  [ ${#SETUP_PNAMES[@]} -gt 0 ] || return 0

  ui_multi "Copy existing profiles/logins from this machine into the container" "${pre[*]}" "${labels[@]}"
  for i in "${!SETUP_PNAMES[@]}"; do
    [ "${UI_CHECKED[i]}" = 1 ] && SETUP_MIGRATE+=("$i")
  done
  [ ${#SETUP_MIGRATE[@]} -gt 0 ] || return 0

  for i in "${SETUP_MIGRATE[@]}"; do dl+=("${labels[i]}"); dz+=(0); done
  ui_multi "Delete any of these from THIS machine after a verified copy? (default: keep)" "${dz[*]}" "${dl[@]}"
  for i in "${!SETUP_MIGRATE[@]}"; do
    [ "${UI_CHECKED[i]}" = 1 ] && SETUP_DELETE+=("${SETUP_MIGRATE[i]}")
  done
  [ ${#SETUP_DELETE[@]} -gt 0 ] || return 0

  echo
  warn "These will be permanently deleted from this machine once copied:"
  for i in "${SETUP_DELETE[@]}"; do echo "    ~/${SETUP_PPATHS[i]// /, ~/}"; done
  IFS= read -r -p "Type 'delete' to confirm (anything else keeps them): " ans </dev/tty
  if [ "$ans" != delete ]; then
    SETUP_DELETE=()
    ok "Keeping local copies"
  fi
}

profile_names() { # indexes... -> their profile names, space-separated
  local i out=""
  for i in "$@"; do out+="${SETUP_PNAMES[i]} "; done
  echo "${out% }"
}

setup_summary() {
  echo
  printf '%sSummary for %s%s\n' "$(_ui_c 1)" "$NAME" "$(_ui_c 0)"
  printf '  image: %s (%s family)\n' "$BASE_IMAGE" "$FAMILY"
  if use_vpn; then
    printf '  VPN: %s (%s%s) · credentials: %s · DNS: Quad9 over TLS in the tunnel\n' \
      "$VPN" "$VPN_TYPE" "${VPN_COUNTRIES:+, exit: $VPN_COUNTRIES}" "$(secret_store_label "$SECRET_STORE")"
  else
    printf '  VPN: NONE (direct) · DNS: Quad9\n'
  fi
  printf '  network: %s   GPU: %s   sudo: %s   cpus: %s   memory: %s\n' "$NET" "$GPU" "$SUDO" "${CPUS:-∞}" "${MEMORY:-∞}"
  printf '  agents: %s\n' "${AGENTS:-(none)}"
  printf '  ports: %s\n' "$PORTS"
  if ssh_access_on; then
    printf '  SSH access: yes (ssh on localhost:%s, host %s)\n' "$SSH_PORT" "$(ssh_alias)"
  else
    printf '  SSH access: no\n'
  fi
  [ -z "$SETUP_PROJECT" ] || printf '  copy project: %s → ~/work/\n' "$SETUP_PROJECT"
  [ ${#SETUP_MIGRATE[@]} = 0 ] || printf '  import profiles: %s\n' "$(profile_names "${SETUP_MIGRATE[@]}")"
  if [ ${#SETUP_DELETE[@]} -gt 0 ]; then
    printf '  %sthen delete locally: %s%s\n' "$(_ui_c 33)" "$(profile_names "${SETUP_DELETE[@]}")" "$(_ui_c 0)"
  fi
  echo
}

setup_apply() {
  local had_vpn=0 has_vpn=0 failed=0 i
  # Switching VPN on/off changes the network mode, so the container must be recreated
  ctr_exists "$(gname)" && had_vpn=1
  save_cfg
  save_vpn
  ssh_access_on || ssh_client_remove
  use_vpn && has_vpn=1
  if exists && [ $has_vpn != $had_vpn ]; then docker rm -f "$(cname)" >/dev/null; fi

  # Test the VPN before the (slow) image build
  if use_vpn; then
    ctr_exists "$(gname)" || check_ports_free
    vpn_check_loop || warn "Continuing without a working VPN: the container has no internet until it connects"
  fi
  bring_up

  if [ -n "$SETUP_PROJECT" ]; then
    info "Copying $SETUP_PROJECT into ~/work/"
    cp_in "$SETUP_PROJECT" work
  fi

  for i in "${SETUP_MIGRATE[@]}"; do
    info "Importing ${SETUP_PNAMES[i]} profile"
    # shellcheck disable=SC2086 # several paths
    if ! copy_profile ${SETUP_PPATHS[i]}; then
      failed=1
      warn "Not deleting ${SETUP_PNAMES[i]} locally because the copy could not be verified"
      continue
    fi
    ok "Imported ~/${SETUP_PPATHS[i]// /, ~/}"
    if [[ " ${SETUP_DELETE[*]} " == *" $i "* ]]; then
      # shellcheck disable=SC2086 # several paths
      (cd "$HOME" && rm -rf -- ${SETUP_PPATHS[i]})
      ok "Deleted local ~/${SETUP_PPATHS[i]// /, ~/}"
    fi
  done

  info "Syncing agents: ${AGENTS:-(none)}"
  dexec bash -lc "sand-agent sync $AGENTS" || { failed=1; warn "Some agents failed to install"; }
  finish_up

  echo
  ok "Container '$NAME' is ready."
  echo "   sand tui -n $NAME      # zellij dashboard with the agent launcher"
  echo "   sand shell -n $NAME    # plain shell"
  echo "   sand ports -n $NAME    # browser URLs"
  if ssh_access_on; then
    echo "   sand code -n $NAME     # open your editor connected to the container (or: ssh $(ssh_alias))"
  fi
  [ "$failed" = 0 ] || warn "Finished with warnings (see above)"
}

# `sand setup`: create or reconfigure a container.
# shellcheck shell=bash

setup_usage() {
  cat <<'EOF'
usage: sand setup [-n NAME] [--image IMAGE] [--defaults] [--insecure-plain-secrets]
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
      --image) image_arg="${2:-}"; [ -n "$image_arg" ] || die "--image needs a value"; shift ;;
      --image=*) image_arg="${1#*=}" ;;
      --insecure-plain-secrets) plain_secrets=1 ;;
      -h|--help) setup_usage; return 0 ;;
      *) setup_usage >&2; die "Unknown option: $1" ;;
    esac
    shift
  done
  [ $interactive = 0 ] || is_tty || die "setup is interactive; run it in a terminal (or use --defaults)"
  SETUP_INTERACTIVE=$interactive

  # 1. Which container
  if [ -z "${NAME:-}" ] && [ $interactive = 1 ]; then
    local -a list opts; mapfile -t list < <(instances)
    opts=("+ New container" "${list[@]}")
    if [ ${#list[@]} -gt 0 ]; then ui_select "Create or reconfigure?" 0 "${opts[@]}"; else UI_INDEX=0; fi
    if [ "$UI_INDEX" = 0 ]; then
      while true; do
        ui_input "Name for the new container (e.g. your project name)" "$([ ${#list[@]} = 0 ] && echo main)"
        NAME="$UI_VALUE"; valid_name "$NAME" && [ ! -f "$(cfg_file)" ] && break
        warn "Use a-z, 0-9, . _ - and a name not already taken"
      done
    else NAME="${list[$((UI_INDEX - 1))]}"; fi
  fi
  NAME="${NAME:-main}"; valid_name "$NAME" || die "Invalid name '$NAME'"
  load_cfg
  [ -z "$PORTS" ] && PORTS="$(suggest_ports)"
  # Interactive: preselect what is actually installed (agents may have been changed with `ai`)
  if [ $interactive = 1 ] && running; then AGENTS="$(dexec sand-agent list | xargs)"; fi

  local -a cat_names cat_desc
  mapfile -t cat_names < <(agent_catalog | cut -f1)
  mapfile -t cat_desc  < <(agent_catalog | cut -f2)

  local project="" mig=() del=() i
  local -a pnames=() ppaths=()
  if [ -n "$image_arg" ]; then BASE_IMAGE="$image_arg"; resolve_family || die "Pick another image"
  elif [ $interactive = 0 ] && [ "$CONFIGURED" = 0 ]; then
    FAMILY="$(distro_field "$(distro_for_repo "$(image_repo "$BASE_IMAGE")")" 5)"; FAMILY="${FAMILY:-apt}"
  fi

  if [ $interactive = 1 ]; then
    printf '\n\e[1mConfiguring container \e[36m%s\e[0m%s\n' "$NAME" "$([ "$CONFIGURED" = 1 ] && echo ' (existing: current values preselected)')"

    local old_image="$BASE_IMAGE"
    [ -n "$image_arg" ] || pick_base_image
    if [ -n "$IMAGE" ] && [ "$BASE_IMAGE" != "$old_image" ]; then
      warn "Base image changed: the imported system snapshot will be replaced by a fresh $BASE_IMAGE image (home is kept)"; IMAGE=""
    fi

    local opts=() def=0
    for i in "${!NETS[@]}"; do opts+=("$(printf '%-7s %s' "${NETS[i]}" "${NET_DESC[${NETS[i]}]}")"); [ "${NETS[i]}" = "$NET" ] && def=$i; done
    ui_select "Network access" "$def" "${opts[@]}"; NET="${NETS[$UI_INDEX]}"

    setup_vpn

    if gpu_available; then
      ui_select "NVIDIA GPU passthrough" "$([ "$GPU" = yes ] && echo 1 || echo 0)" "no" "yes"
      GPU="$([ "$UI_INDEX" = 1 ] && echo yes || echo no)"
    else GPU=no; warn "No NVIDIA container runtime detected: GPU option unavailable"; fi

    ui_select "sudo inside the container" "$([ "$SUDO" = yes ] && echo 0 || echo 1)" \
      "yes  (agents can install system packages)" "no   (stricter: no privilege escalation)"
    SUDO="$([ "$UI_INDEX" = 0 ] && echo yes || echo no)"

    local pre=() labels=()
    for i in "${!cat_names[@]}"; do
      labels+=("$(printf '%-9s %s' "${cat_names[i]}" "${cat_desc[i]}")")
      [[ " $AGENTS " == *" ${cat_names[i]} "* ]] && pre+=(1) || pre+=(0)
    done
    [ "$FAMILY" = apk ] && warn "Alpine is experimental: agents that ship glibc-only programs may not run."
    ui_multi "AI agents to install (unticking removes an installed agent)" "${pre[*]}" "${labels[@]}"
    AGENTS=""; for i in "${!cat_names[@]}"; do [ "${UI_CHECKED[i]}" = 1 ] && AGENTS+="${cat_names[i]} "; done
    AGENTS="${AGENTS% }"

    local ed_note="no supported editor found on this computer yet"
    if ed_note="$(default_editor 2>/dev/null)"; then ed_note="'sand code' opens $(editor_field "$ed_note" 2)"; fi
    ui_select "Editor access over SSH: VS Code, VSCodium, Cursor, Zed, JetBrains... ($ed_note)" \
      "$([ "$SSH_ACCESS" = yes ] && echo 1 || echo 0)" "no" "yes"
    if [ "$UI_INDEX" = 1 ]; then SSH_ACCESS=yes; [ -n "$SSH_PORT" ] || SSH_PORT="$(suggest_ssh_port)"; else SSH_ACCESS=no; fi

    while true; do
      ui_input "Ports to publish on localhost (N, A-B, or host:container)" "$PORTS"
      valid_ports "$UI_VALUE" && { PORTS="$UI_VALUE"; break; }
      warn "Use space-separated N, A-B or host:container entries (e.g. 3000 5173 3100-3110:3000-3010)"
    done
    local ncpu; ncpu="$(docker_cpus)"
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

    ui_input "Copy a project folder into ~/work? (host path, empty = skip)" ""
    project="${UI_VALUE/#\~/$HOME}"
    [ -z "$project" ] || [ -e "$project" ] || { warn "Not found: $project (skipping)"; project=""; }

    # Profiles found on this machine
    local -a plabels=() ppre=()
    local entry n l paths present size
    for entry in "${PROFILES[@]}"; do
      IFS='|' read -r n l paths <<<"$entry"
      present="$(profile_paths_present "$paths" | xargs)"
      [ -z "$present" ] && continue
      # shellcheck disable=SC2086 # several paths
      size="$(cd "$HOME" && du -csh $present 2>/dev/null | tail -1 | cut -f1)"
      pnames+=("$n"); ppaths+=("$present")
      plabels+=("$(printf '%-20s ~/%s  (%s)' "$l" "${present// /, ~/}" "$size")")
      [[ " $AGENTS " == *" $n "* ]] && ppre+=(1) || ppre+=(0)
    done
    if [ ${#pnames[@]} -gt 0 ]; then
      ui_multi "Copy existing profiles/logins from this machine into the container" "${ppre[*]}" "${plabels[@]}"
      for i in "${!pnames[@]}"; do [ "${UI_CHECKED[i]}" = 1 ] && mig+=("$i"); done
      if [ ${#mig[@]} -gt 0 ]; then
        local dl=() dz=()
        for i in "${mig[@]}"; do dl+=("${plabels[i]}"); dz+=(0); done
        ui_multi "Delete any of these from THIS machine after a verified copy? (default: keep)" "${dz[*]}" "${dl[@]}"
        for i in "${!mig[@]}"; do [ "${UI_CHECKED[i]}" = 1 ] && del+=("${mig[i]}"); done
        if [ ${#del[@]} -gt 0 ]; then
          echo; warn "These will be permanently deleted from this machine once copied:"
          for i in "${del[@]}"; do echo "    ~/${ppaths[i]// /, ~/}"; done
          local ans; IFS= read -r -p "Type 'delete' to confirm (anything else keeps them): " ans </dev/tty
          [ "$ans" = delete ] || { del=(); ok "Keeping local copies"; }
        fi
      fi
    fi
  fi

  # Where VPN credentials go
  if use_vpn && [ "$VPN_SECRETS_CHANGED" = 1 ]; then
    if [ $plain_secrets = 1 ]; then SECRET_STORE=plain; warn "VPN credentials will be stored UNENCRYPTED in $SECRETS_DIR"
    else SECRET_STORE="$(choose_secret_backend)"; fi
  fi
  use_vpn && [ -z "$SECRET_KEYS" ] && [ "$VPN_SECRETS_CHANGED" = 0 ] && die "VPN '$VPN' has no stored credentials. Run 'sand setup -n $NAME' in a terminal to enter them."

  if [ $interactive = 1 ]; then
    echo
    printf '\e[1mSummary for %s\e[0m\n' "$NAME"
    printf '  image: %s (%s family)\n' "$BASE_IMAGE" "$FAMILY"
    printf '  VPN: %s\n' "$(use_vpn && echo "$VPN ($VPN_TYPE${VPN_COUNTRIES:+, exit: $VPN_COUNTRIES}) · credentials: $(secret_store_label "$SECRET_STORE") · DNS: Quad9 over TLS in the tunnel" || echo "NONE (direct) · DNS: Quad9")"
    printf '  network: %s   GPU: %s   sudo: %s   cpus: %s   memory: %s\n' "$NET" "$GPU" "$SUDO" "${CPUS:-∞}" "${MEMORY:-∞}"
    printf '  agents: %s\n  ports: %s\n' "${AGENTS:-(none)}" "$PORTS"
    printf '  SSH access: %s\n' "$(ssh_access_on && echo "yes (ssh on localhost:$SSH_PORT, host $(ssh_alias))" || echo no)"
    [ -n "$project" ] && printf '  copy project: %s → ~/work/\n' "$project"
    [ ${#mig[@]} -gt 0 ] && printf '  import profiles: %s\n' "$(for i in "${mig[@]}"; do printf '%s ' "${pnames[i]}"; done)"
    [ ${#del[@]} -gt 0 ] && printf '  \e[33mthen delete locally: %s\e[0m\n' "$(for i in "${del[@]}"; do printf '%s ' "${pnames[i]}"; done)"
    echo
    ui_confirm "Apply?" y || die "Aborted: nothing changed"
  fi

  # Switching VPN on/off changes the network mode, so the container must be recreated
  local had_vpn=0; [ "$(ctr_state "$(gname)")" != absent ] && had_vpn=1
  save_cfg; save_vpn
  ssh_access_on || ssh_client_remove
  local has_vpn=0; use_vpn && has_vpn=1
  if exists && [ $has_vpn != $had_vpn ]; then docker rm -f "$(cname)" >/dev/null; fi

  # Test the VPN before the (slow) image build
  if use_vpn; then
    [ "$(ctr_state "$(gname)")" != absent ] || check_ports_free
    vpn_check_loop || warn "Continuing without a working VPN: the container has no internet until it connects"
  fi
  bring_up

  if [ -n "$project" ]; then
    info "Copying $project into ~/work/"
    cp_in "$project" work
  fi

  local failed=0
  for i in "${mig[@]}"; do
    info "Importing ${pnames[i]} profile"
    # shellcheck disable=SC2086
    if copy_profile ${ppaths[i]}; then
      ok "Imported ~/${ppaths[i]// /, ~/}"
      if [[ " ${del[*]} " == *" $i "* ]]; then
        # shellcheck disable=SC2086
        (cd "$HOME" && rm -rf -- ${ppaths[i]}); ok "Deleted local ~/${ppaths[i]// /, ~/}"
      fi
    else failed=1; warn "Not deleting ${pnames[i]} locally because the copy could not be verified"; fi
  done

  info "Syncing agents: ${AGENTS:-(none)}"
  # shellcheck disable=SC2086
  dexec bash -lc "sand-agent sync $AGENTS" || { failed=1; warn "Some agents failed to install"; }
  finish_up

  echo
  ok "Container '$NAME' is ready."
  echo "   sand tui -n $NAME      # zellij dashboard with the agent launcher"
  echo "   sand shell -n $NAME    # plain shell"
  echo "   sand ports -n $NAME    # browser URLs"
  if ssh_access_on; then echo "   sand code -n $NAME     # open your editor connected to the container (or: ssh $(ssh_alias))"; fi
  [ "$failed" = 0 ] || warn "Finished with warnings (see above)"
}

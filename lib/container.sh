# The agent container: run arguments, create/start, firewall, bring-up.
# shellcheck shell=bash

run_args() {
  local -a a=(--name "$(cname)" --init)
  if use_vpn; then
    a+=(--network "container:$(gname)")   # all traffic goes through the VPN gateway
  else
    a+=(--hostname "$NAME" --network "$(nname)" --dns 9.9.9.9 --dns 149.112.112.112)   # Quad9, not your ISP
  fi
  a+=(
    -v "$(vname):/home/dev"
    --cap-drop ALL
    --cap-add CHOWN --cap-add DAC_OVERRIDE --cap-add FOWNER --cap-add FSETID --cap-add KILL
    --cap-add SETGID --cap-add SETUID --cap-add SETPCAP --cap-add SETFCAP
    --cap-add NET_BIND_SERVICE --cap-add AUDIT_WRITE
    --pids-limit 4096
    --tmpfs "/run/sand:size=64k,mode=755"   # the firewall marker: gone after any restart, like the rules
    --restart no
    -e SAND_NAME="$NAME" -e SAND_PORTS="$PORTS"
    --label sand.name="$NAME"
  )
  [ "$SUDO" = no ] && a+=(--security-opt no-new-privileges)
  local cpus; cpus="$(effective_cpus)"
  [ -n "$cpus" ] && a+=(--cpus "$cpus")
  [ -n "$MEMORY" ] && a+=(--memory "$MEMORY")
  [ "$GPU" = yes ] && a+=(--gpus all)
  use_vpn || mapfile -t -O "${#a[@]}" a < <(port_args)
  printf '%s\n' "${a[@]}"
}

docker_cpus() { docker info --format '{{.NCPU}}' 2>/dev/null | grep -E '^[0-9]+$' || true; }

effective_cpus() { # CPUS, capped at what Docker has (a saved 4 still works on a 2-core machine or VM)
  [ -n "$CPUS" ] || return 0
  local n; n="$(docker_cpus)"
  if [ -n "$n" ] && awk -v c="$CPUS" -v n="$n" 'BEGIN{exit !(c > n)}'; then echo "$n"; else echo "$CPUS"; fi
}

config_hash() {
  { run_args; docker image inspect -f '{{.Id}}' "$(iname)"
    if use_vpn; then docker container inspect -f '{{.Id}}' "$(gname)" 2>/dev/null || true; fi; } | sha256 | cut -c1-16
}

create_or_start() {
  local hash cur
  docker network inspect "$(nname)" >/dev/null 2>&1 || docker network create "$(nname)" >/dev/null
  if use_vpn; then
    ctr_exists "$(gname)" || check_ports_free
    start_gateway || die "VPN did not connect. Check it with 'sand vpn-logs -n $NAME', or re-enter credentials with 'sand setup -n $NAME'."
  else
    exists || check_ports_free
  fi
  hash="$(config_hash)"
  if exists; then
    cur="$(docker container inspect -f '{{index .Config.Labels "sand.hash"}}' "$(cname)")"
    if [ "$cur" != "$hash" ]; then
      info "Settings or image changed: recreating container (your home volume is kept)"
      docker rm -f "$(cname)" >/dev/null
    fi
  fi
  if ! exists; then
    info "Creating container $(cname)"
    local -a args; mapfile -t args < <(run_args)
    docker create "${args[@]}" --label sand.hash="$hash" "$(iname)" >/dev/null
  fi
  running || { docker start "$(cname)" >/dev/null; ok "Started $(cname)"; }
}

firewall() { # mode
  local -a vpnarg=(); use_vpn && vpnarg=(vpn)
  docker run --rm -i --network "container:$(cname)" \
    --cap-drop ALL --cap-add NET_ADMIN --cap-add NET_RAW -u root \
    --entrypoint /opt/sand/firewall.sh "$(iname)" "$1" "${vpnarg[@]}" <"$(allowlist_file)" >/dev/null \
    || die "Failed to apply firewall: refusing to leave the container running unprotected"
  local label; label="$1$(use_vpn && echo " · via VPN ($VPN)" || echo " · NO VPN")"
  docker exec -u root "$(cname)" sh -c 'mkdir -p /run/sand && printf "%s\n" "$1" >/run/sand/net' sh "$label"
}

dexec() { docker exec -u dev -w /home/dev "$(cname)" "$@"; }

# Set while a strict container runs with the looser 'nolan' rules (for installs). If sand stops
# before finish_up, the exit trap puts the strict rules back, or stops the container.
FIREWALL_RELAXED=""
relax_firewall() { FIREWALL_RELAXED=1; firewall nolan; }

restore_firewall() { # exit trap: never leave a strict container on the relaxed rules
  [ -n "$FIREWALL_RELAXED" ] || return 0
  FIREWALL_RELAXED=""
  warn "sand stopped while the firewall of '$NAME' was relaxed for installs: restoring strict"
  if ! ( firewall strict ) >/dev/null 2>&1; then
    docker stop -t 3 "$(cname)" >/dev/null 2>&1 || true
    warn "Could not restore the strict firewall, so $(cname) was stopped. Start it again with: sand up -n $NAME"
  fi
}

# Start the container with the right firewall; installs use 'nolan' temporarily when strict.
bring_up() {
  ensure_image
  create_or_start
  if [ "$NET" = strict ]; then relax_firewall; else firewall "$NET"; fi
  dexec sand-init >/dev/null 2>&1 || dexec sand-init
}
finish_up() {
  firewall "$NET"; FIREWALL_RELAXED=""; ok "Firewall: $NET"
  if ssh_access_on; then ssh_client_setup; fi
  return 0
}

firewall_applied() { # the rules live in the network namespace and the marker in a tmpfs: both go with a restart
  docker exec "$(cname)" test -f /run/sand/net >/dev/null 2>&1
}

ensure_running() {
  require_cfg
  local had_lock="$LOCK_FD"
  lock_instance   # another sand may be starting it right now
  if ! running; then bring_up; finish_up
  elif ! firewall_applied; then   # started outside sand (Docker Desktop, docker start, a reboot policy)
    warn "'$NAME' was started without its firewall: applying it now"
    finish_up
  fi
  [ -n "$had_lock" ] || unlock_instance   # a shell or editor session doesn't hold it
}

remove_instance_resources() {
  docker rm -f "$(cname)" >/dev/null 2>&1 || true
  docker rm -f "$(gname)" >/dev/null 2>&1 || true
  docker volume rm "$(vname)" >/dev/null 2>&1 || true
  docker network rm "$(nname)" >/dev/null 2>&1 || true
  runtime_secrets_clear
}

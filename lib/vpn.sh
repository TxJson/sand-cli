# VPN: provider setup, the gluetun gateway, and connection tests.
# shellcheck shell=bash

# label | gluetun provider id ("" = no VPN)
VPN_PROVIDERS=(
  "Mullvad|mullvad" "Proton VPN|protonvpn" "NordVPN|nordvpn" "Surfshark|surfshark" "IVPN|ivpn"
  "AirVPN|airvpn" "Windscribe|windscribe" "Private Internet Access|private internet access"
  "Custom WireGuard (.conf file)|custom"
  "None: direct connection (exposes your real IP & location)|"
)
VPN_SECRETS_CHANGED=0

vpn_provider_known() { # gluetun provider id -> 0 if setup offers it
  local p; for p in "${VPN_PROVIDERS[@]}"; do [ -n "$1" ] && [ "${p#*|}" = "$1" ] && return 0; done; return 1
}

ui_secret() { # prompt -> UI_VALUE (shown as *, so a paste is visible without revealing it)
  local c rest
  UI_VALUE=""; UI_TTY_TOUCHED=1
  printf '\n%s%s%s: ' "$(_ui_c '1;36')" "$1" "$(_ui_c 0)" >/dev/tty
  while IFS= read -rsn1 c </dev/tty; do
    case "$c" in
      "") break ;;                                   # Enter
      $'\x7f'|$'\b')                                 # Backspace
        if [ -n "$UI_VALUE" ]; then UI_VALUE="${UI_VALUE%?}"; printf '\b \b' >/dev/tty; fi ;;
      $'\x15')                                       # Ctrl-U: clear
        while [ -n "$UI_VALUE" ]; do UI_VALUE="${UI_VALUE%?}"; printf '\b \b' >/dev/tty; done ;;
      $'\e') IFS= read -rsn5 -t 0.05 rest </dev/tty || true ;;   # arrow keys etc.: ignore
      [[:cntrl:]]) ;;                                # other control characters (\r from a paste)
      *) UI_VALUE+="$c"; printf '*' >/dev/tty ;;
    esac
  done
  printf '\n' >/dev/tty
}

valid_wg_key() { [[ "$1" =~ ^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw480]=$ ]]; }   # 32 bytes, base64
clean_addresses() { tr -d '[:space:]' <<<"$1"; }   # "10.2.0.2/32, fd00::2/128" -> "10.2.0.2/32,fd00::2/128"

setup_vpn() { # interactive; fills VPN* settings and PENDING_SECRETS
  local i def=0 labels=() ids=() l id
  for i in "${!VPN_PROVIDERS[@]}"; do
    IFS='|' read -r l id <<<"${VPN_PROVIDERS[i]}"; labels+=("$l"); ids+=("$id")
    [ "$id" = "$VPN" ] && def=$i
  done
  [ "$CONFIGURED" = 0 ] && def=0
  ui_select "VPN for ALL container traffic (kill switch: no VPN = no internet)" "$def" "${labels[@]}"
  local new="${ids[$UI_INDEX]}" label="${labels[$UI_INDEX]}"
  if [ -z "$new" ]; then
    warn "No VPN: traffic leaves from this machine's IP. DNS still goes to Quad9, not your ISP."
    VPN=""; return
  fi

  if [ "$new" = "$VPN" ] && [ -n "$SECRET_KEYS" ]; then
    ui_select "Keep the saved $label credentials? (stored in: $(secret_store_label "$SECRET_STORE"))" 0 "yes, keep them" "no, enter new ones"
    [ "$UI_INDEX" = 0 ] && return
  fi
  VPN="$new"
  enter_vpn_credentials
}

enter_vpn_credentials() {
  PENDING_SECRETS=(); VPN_SECRETS_CHANGED=1
  if [ "$VPN" = custom ]; then
    VPN_TYPE=wireguard
    while true; do
      ui_input "Path to your WireGuard config (.conf from your VPN provider)" ""
      local f="${UI_VALUE/#\~/$HOME}"
      if [ -f "$f" ] && grep -q '^\[Interface\]' "$f"; then secret_put WG_CONF "$(cat "$f")"; break; fi
      warn "Not a WireGuard config file: $f"
    done
    ok "Config stored. You can delete $f now: sand keeps its own protected copy."
    return
  fi
  ui_select "VPN protocol" "$([ "$VPN_TYPE" = openvpn ] && echo 1 || echo 0)" \
    "WireGuard  (fast; recommended)" \
    "OpenVPN over TCP  (slower; looks more like HTTPS, harder to block)"
  if [ "$UI_INDEX" = 0 ]; then
    VPN_TYPE=wireguard
    while true; do
      ui_secret "WireGuard private key (from your provider's WireGuard config generator)"
      valid_wg_key "$UI_VALUE" && break
      warn "That doesn't look like a WireGuard key (44 characters of base64 ending in '=')"
    done
    secret_put WIREGUARD_PRIVATE_KEY "$UI_VALUE"
    while true; do
      ui_input "WireGuard address(es), e.g. 10.64.12.34/32 (empty if your provider doesn't need it)" "$WG_ADDRESSES"
      WG_ADDRESSES="$(clean_addresses "$UI_VALUE")"
      [[ "$WG_ADDRESSES" =~ ^[0-9a-fA-F.:/,]*$ ]] && break
      warn "Use addresses like 10.64.12.34/32, separated by commas"
    done
    if [ "$VPN" = airvpn ]; then ui_secret "WireGuard preshared key"; secret_put WIREGUARD_PRESHARED_KEY "$UI_VALUE"; fi
  else
    VPN_TYPE=openvpn
    ui_input "OpenVPN / service username (not your account login for most providers)" ""
    secret_put OPENVPN_USER "$UI_VALUE"
    ui_secret "OpenVPN / service password"
    secret_put OPENVPN_PASSWORD "$UI_VALUE"
  fi
  ui_input "Exit country (e.g. Switzerland; empty = any). Pick one where your AI providers work" "$VPN_COUNTRIES"
  VPN_COUNTRIES="${UI_VALUE//[[:cntrl:]]/}"
}

save_vpn() { # after save_cfg: store secrets, drop the gateway so it picks them up
  if use_vpn; then
    if [ "$VPN_SECRETS_CHANGED" = 1 ]; then
      secrets_commit; save_cfg
      docker rm -f "$(gname)" >/dev/null 2>&1 || true
      ok "VPN credentials saved in: $(secret_store_label "$SECRET_STORE")"
    fi
  else
    secrets_delete; SECRET_KEYS=""; SECRET_STORE=""; save_cfg
    docker rm -f "$(gname)" >/dev/null 2>&1 || true
  fi
  return 0
}

# ───────────────────────────── gateway ─────────────────────────────
gw_args() {
  local sel; sel="$(selinux_opt)"
  local -a a=(
    --name "$(gname)" --hostname "$NAME"
    --network "$(nname)"
    --cap-add NET_ADMIN --device /dev/net/tun
    --restart no
    -e VPN_SERVICE_PROVIDER="$VPN" -e VPN_TYPE="$VPN_TYPE"
    -e TZ=UTC
    -e FIREWALL_INPUT_PORTS="$(ctr_ports_csv)"
    -e FIREWALL_OUTBOUND_SUBNETS=
    -e HTTP_CONTROL_SERVER_ADDRESS=127.0.0.1:8999
    -e DNS_UPSTREAM_RESOLVER_TYPE=dot -e DNS_UPSTREAM_RESOLVERS=quad9   # local caching resolver → Quad9 over TLS, inside the tunnel
    -e BLOCK_MALICIOUS=on
    -v "$(runtime_dir):/run/secrets:ro$sel"   # secrets as files: never in `docker inspect`
    --label sand.name="$NAME" --label sand.role=vpn
  )
  [ "$VPN_TYPE" = openvpn ] && a+=(-e OPENVPN_PROTOCOL=tcp)
  [ -n "$WG_ADDRESSES" ] && a+=(-e WIREGUARD_ADDRESSES="$WG_ADDRESSES")
  [ -n "$VPN_COUNTRIES" ] && a+=(-e SERVER_COUNTRIES="$VPN_COUNTRIES")
  [ "$VPN" = custom ] && a+=(-v "$(runtime_dir)/wg0.conf:/gluetun/wireguard/wg0.conf:ro$sel")
  mapfile -t -O "${#a[@]}" a < <(port_args)
  printf '%s\n' "${a[@]}"
}

gw_hash() { { gw_args; docker image inspect -f '{{.Id}}' "$GLUETUN_IMAGE" 2>/dev/null; } | sha256 | cut -c1-16; }

vpn_location() {
  docker logs "$(gname)" 2>&1 | grep -o 'Public IP address is .*' | tail -1 | sed 's/Public IP address is //' || true
}

start_gateway() {
  local hash cur
  docker image inspect "$GLUETUN_IMAGE" >/dev/null 2>&1 || { info "Downloading the VPN gateway ($GLUETUN_IMAGE)"; docker pull -q "$GLUETUN_IMAGE" >/dev/null; }
  [ -n "$SECRET_KEYS" ] || die "No VPN credentials stored for '$NAME'. Enter them with: sand setup -n $NAME"
  docker network inspect "$(nname)" >/dev/null 2>&1 || docker network create "$(nname)" >/dev/null
  hash="$(gw_hash)"
  if [ "$(ctr_state "$(gname)")" != absent ]; then
    cur="$(docker container inspect -f '{{index .Config.Labels "sand.hash"}}' "$(gname)")"
    [ "$cur" = "$hash" ] || { info "VPN settings changed: recreating gateway"; docker rm -f "$(cname)" "$(gname)" >/dev/null 2>&1 || true; }
  fi
  gw_running && return 0
  runtime_secrets_write
  if [ "$(ctr_state "$(gname)")" = absent ]; then
    local -a args; mapfile -t args < <(gw_args)
    docker create "${args[@]}" --label sand.hash="$hash" "$GLUETUN_IMAGE" >/dev/null
  fi
  # the agent container must re-join the gateway's fresh network namespace
  if running; then docker stop -t 2 "$(cname)" >/dev/null; fi
  docker start "$(gname)" >/dev/null
  info "Waiting for the VPN tunnel…"
  local i st
  for i in $(seq 1 45); do
    st="$(docker container inspect -f '{{.State.Health.Status}}' "$(gname)" 2>/dev/null || true)"
    if [ "$st" = healthy ]; then runtime_secrets_clear; ok "VPN connected ($(vpn_location))"; return 0; fi
    [ "$(ctr_state "$(gname)")" = running ] || break
    sleep 2
  done
  runtime_secrets_clear
  docker logs --tail 15 "$(gname)" 2>&1 | sed 's/^/    /' >&2
  warn "VPN did not connect. The container stays offline (kill switch)."
  return 1
}

# Tests run inside the gateway, so they go through the tunnel. Pass = DNS works and the
# internet is reachable (by ping or HTTPS: some providers drop ICMP).
vpn_test() { # [host...]
  local hosts=("$@") h dns=0 reach=0
  [ ${#hosts[@]} -gt 0 ] || hosts=(9.9.9.9 quad9.net)
  gw_running || { warn "VPN gateway $(gname) is not running"; return 1; }
  for h in "${hosts[@]}"; do
    if docker exec "$(gname)" ping -c 3 -W 3 "$h" >/dev/null 2>&1; then ok "ping $h through the VPN"; reach=1
    else warn "no ping reply from $h"; fi
    if ! [[ "$h" =~ ^[0-9.]+$ ]]; then
      if docker exec "$(gname)" nslookup "$h" 127.0.0.1 >/dev/null 2>&1; then ok "DNS lookup of $h"; dns=1
      else warn "DNS lookup of $h failed"; fi
    fi
  done
  if docker exec "$(gname)" wget -q -O /dev/null -T 10 --spider https://www.quad9.net/ 2>/dev/null; then ok "HTTPS to www.quad9.net"; reach=1; dns=1
  else warn "HTTPS to www.quad9.net failed"; fi
  [ $reach = 1 ] && [ $dns = 1 ]
}

# Setup: start the gateway and test it before spending minutes on the image build.
vpn_check_loop() {
  while true; do
    if start_gateway && vpn_test; then ok "VPN works (exit: $(vpn_location))"; return 0; fi
    is_tty || die "VPN test failed. See 'sand vpn-logs -n $NAME'."
    ui_select "The VPN test failed. What now?" 0 "Try again" "Enter the credentials again" "Continue anyway (the container stays offline until the VPN works)" "Abort setup"
    case "$UI_INDEX" in
      0) docker rm -f "$(gname)" >/dev/null 2>&1 || true ;;
      1) enter_vpn_credentials; save_cfg; save_vpn ;;
      2) return 1 ;;
      3) die "Aborted. Settings are saved; fix them with 'sand setup -n $NAME'" ;;
    esac
  done
}

cmd_vpn() {
  resolve_name; require_cfg
  use_vpn || { warn "'$NAME' has no VPN: traffic leaves directly from this machine"; return; }
  local st; st="$(docker container inspect -f '{{.State.Health.Status}}' "$(gname)" 2>/dev/null)" || st=""
  printf 'VPN provider: %s (%s)   gateway: %s\n' "$VPN" "$VPN_TYPE" "${st:-absent}"
  printf 'Exit IP / location: %s\n' "$(vpn_location)"
  printf 'Credentials: %s\n' "$(secret_store_label "$SECRET_STORE")"
  printf 'DNS: DNS-over-TLS via the tunnel (gluetun) · kill switch: on\n'
}
cmd_vpn_logs() { resolve_name; require_cfg; docker logs -f --tail 50 "$(gname)"; }
cmd_vpn_test() { # [host...]
  positional 0 "" "$@"; set -- "${ARGS[@]+"${ARGS[@]}"}"
  resolve_name; require_cfg
  use_vpn || die "'$NAME' has no VPN to test"
  gw_running || die "VPN gateway $(gname) is not running. Start it with 'sand up -n $NAME'; see why with 'sand vpn-logs -n $NAME'"
  vpn_test "$@" && ok "VPN works" || die "VPN test failed (see 'sand vpn-logs -n $NAME')"
}

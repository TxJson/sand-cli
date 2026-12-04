#!/usr/bin/env bash
# Egress firewall for an sand container. Run from a short-lived helper container that
# shares the box's network namespace and holds NET_ADMIN (the box itself never does,
# so nothing inside it, even root, can change these rules).
#   firewall.sh open|nolan|strict [vpn]   (strict reads an allowlist of domains/IP ranges on stdin)
# With "vpn" the netns belongs to the gluetun gateway: only traffic leaving through the
# tunnel (tun0) is filtered here; everything else is gluetun's kill switch's job.
#
# Changing the rules never opens a gap: the allowlist is resolved first (under the old rules),
# the new rules are built complete in a second chain, and then OUTPUT's jump moves to it in one
# step. The rules alternate between two chains, SAND_OUT_A and SAND_OUT_B.
#
# Connections the container opened are checked packet by packet, so a connection made under
# looser rules (e.g. during an install) stops when stricter ones apply. Only replies to
# connections coming in (published ports, editor SSH) are let through as established.
set -euo pipefail
mode="$1"; vpn="${2:-}"
case "$mode" in open|nolan|strict) ;; *) echo "usage: $0 open|nolan|strict [vpn]" >&2; exit 1 ;; esac
PRIVATE="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 192.0.0.0/24 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4"

resolve4() { # name -> IPv4 addresses (glibc getent knows ahostsv4; musl's only knows hosts)
  { timeout 5 getent ahostsv4 "$1" 2>/dev/null || timeout 5 getent hosts "$1"; } | awk '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $1}'
}

# ── 1. everything strict allows, resolved before any rule changes ──
allow=()
if [ "$mode" = strict ]; then
  # DNS upstream (Quad9): Docker's resolver / gluetun query it from this namespace
  allow+=(9.9.9.9 149.112.112.112)
  [ "$vpn" = vpn ] && allow+=(1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4)   # gluetun's health and MTU checks
  while read -r line || [ -n "$line" ]; do
    entry="${line%%#*}"; entry="$(echo "$entry" | tr -d '[:space:]')"
    [ -z "$entry" ] && continue
    if [[ "$entry" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$ ]]; then   # IP or CIDR range
      allow+=("$entry"); continue
    fi
    # several lookups: load-balanced names rotate through addresses
    while read -r ip; do [ -n "$ip" ] && allow+=("$ip"); done < <(for _ in 1 2 3; do resolve4 "$entry"; done | sort -u)
  done
fi

# ── 2. the new rules, in the chain OUTPUT doesn't use now ──
new_chain() { # cmd -> the chain to build in (SAND_OUT_A or SAND_OUT_B)
  if "$1" -w -C OUTPUT -j SAND_OUT_A 2>/dev/null; then echo SAND_OUT_B; else echo SAND_OUT_A; fi
}

start_chain() { # cmd chain: empty chain with the rules every mode shares
  local t="$1" c="$2"
  "$t" -w -N "$c" 2>/dev/null || "$t" -w -F "$c"
  "$t" -w -A "$c" -o lo -j RETURN
  "$t" -w -A "$c" -m conntrack --ctstate ESTABLISHED,RELATED --ctdir REPLY -j RETURN
}

# ── 3. switch OUTPUT to the new chain, then drop the old ones ──
switch_to() { # cmd chain
  local t="$1" c="$2" old
  "$t" -w -I OUTPUT 1 -j "$c"
  for old in SAND_OUT_A SAND_OUT_B SAND_OUT; do   # SAND_OUT: the single chain of older versions
    [ "$old" = "$c" ] && continue
    while "$t" -w -D OUTPUT -j "$old" 2>/dev/null; do :; done
    if "$t" -w -F "$old" 2>/dev/null; then "$t" -w -X "$old"; fi
  done
}

chain="$(new_chain iptables)"
start_chain iptables "$chain"
[ "$vpn" = vpn ] && iptables -w -A "$chain" ! -o tun0 -j RETURN
if [ "$mode" != open ]; then
  for net in $PRIVATE; do
    iptables -w -A "$chain" -d "$net" -p tcp -j REJECT --reject-with tcp-reset
    iptables -w -A "$chain" -d "$net" -j REJECT --reject-with icmp-admin-prohibited
  done
fi
if [ "$mode" = strict ]; then
  for ip in "${allow[@]}"; do iptables -w -A "$chain" -d "$ip" -j RETURN; done
  iptables -w -A "$chain" -p tcp -j REJECT --reject-with tcp-reset
  iptables -w -A "$chain" -j REJECT --reject-with icmp-admin-prohibited
  echo "strict: allowed ${#allow[@]} addresses"
fi
switch_to iptables "$chain"

# No IPv6 egress except loopback unless fully open
if command -v ip6tables >/dev/null && ip6tables -w -L >/dev/null 2>&1; then
  chain6="$(new_chain ip6tables)"
  start_chain ip6tables "$chain6"
  [ "$mode" = open ] || ip6tables -w -A "$chain6" -j REJECT
  switch_to ip6tables "$chain6"
fi
echo "firewall: $mode${vpn:+ (via vpn)}"

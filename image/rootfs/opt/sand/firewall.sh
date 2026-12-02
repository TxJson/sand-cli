#!/usr/bin/env bash
# Egress firewall for an sand container. Run from a short-lived helper container that
# shares the box's network namespace and holds NET_ADMIN (the box itself never does,
# so nothing inside it, even root, can change these rules).
#   firewall.sh open|nolan|strict [vpn]   (strict reads an allowlist of domains/IP ranges on stdin)
# With "vpn" the netns belongs to the gluetun gateway: only traffic leaving through the
# tunnel (tun0) is filtered here; everything else is gluetun's kill switch's job.
set -euo pipefail
mode="$1"; vpn="${2:-}"
CHAIN=SAND_OUT
PRIVATE="10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 169.254.0.0/16 100.64.0.0/10 192.0.0.0/24 198.18.0.0/15 224.0.0.0/4 240.0.0.0/4"

resolve4() { # name -> IPv4 addresses (glibc getent knows ahostsv4; musl's only knows hosts)
  { timeout 5 getent ahostsv4 "$1" 2>/dev/null || timeout 5 getent hosts "$1"; } | awk '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $1}'
}

reset_chain() { # cmd
  local t="$1"
  $t -w -N "$CHAIN" 2>/dev/null || $t -w -F "$CHAIN"
  $t -w -C OUTPUT -j "$CHAIN" 2>/dev/null || $t -w -I OUTPUT 1 -j "$CHAIN"
  $t -w -A "$CHAIN" -o lo -j RETURN
  $t -w -A "$CHAIN" -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
}

reset_chain iptables
[ "$vpn" = vpn ] && iptables -w -A "$CHAIN" ! -o tun0 -j RETURN
case "$mode" in
  open) ;;
  nolan|strict)
    for net in $PRIVATE; do
      iptables -w -A "$CHAIN" -d "$net" -p tcp -j REJECT --reject-with tcp-reset
      iptables -w -A "$CHAIN" -d "$net" -j REJECT --reject-with icmp-admin-prohibited
    done
    if [ "$mode" = strict ]; then
      count=0
      # DNS upstream (Quad9): Docker's resolver / gluetun query it from this namespace
      for ip in 9.9.9.9 149.112.112.112; do iptables -w -A "$CHAIN" -d "$ip" -j RETURN; done
      if [ "$vpn" = vpn ]; then  # gluetun's health and MTU checks
        for ip in 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4; do iptables -w -A "$CHAIN" -d "$ip" -j RETURN; done
      fi
      while read -r line || [ -n "$line" ]; do
        entry="${line%%#*}"; entry="$(echo "$entry" | tr -d '[:space:]')"
        [ -z "$entry" ] && continue
        if [[ "$entry" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(/[0-9]+)?$ ]]; then   # IP or CIDR range
          iptables -w -A "$CHAIN" -d "$entry" -j RETURN; count=$((count+1)); continue
        fi
        # several lookups: load-balanced names rotate through addresses
        for ip in $(for _ in 1 2 3; do resolve4 "$entry"; done | sort -u); do
          iptables -w -A "$CHAIN" -d "$ip" -j RETURN; count=$((count+1))
        done
      done
      iptables -w -A "$CHAIN" -p tcp -j REJECT --reject-with tcp-reset
      iptables -w -A "$CHAIN" -j REJECT --reject-with icmp-admin-prohibited
      echo "strict: allowed $count addresses"
    fi ;;
  *) echo "usage: $0 open|nolan|strict" >&2; exit 1 ;;
esac

# No IPv6 egress except loopback unless fully open
if command -v ip6tables >/dev/null && ip6tables -w -L >/dev/null 2>&1; then
  reset_chain ip6tables
  [ "$mode" = open ] || ip6tables -w -A "$CHAIN" -j REJECT
fi
echo "firewall: $mode${vpn:+ (via vpn)}"

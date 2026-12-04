#!/usr/bin/env bats
# image/rootfs/opt/sand/firewall.sh against a fake iptables: rule order, never an open window.
load helpers
FW="$REPO_ROOT/image/rootfs/opt/sand/firewall.sh"

setup() {
  export FW_STATE="$BATS_TEST_TMPDIR/fw"; mkdir -p "$FW_STATE"
  export PATH="$REPO_ROOT/tests/fwbin:$PATH"
}

fw() { printf 'example.com\n10.9.0.0/16\n# comment\n' | "$FW" "$@"; }
line_of() { grep -n -- "$1" "$FW_STATE/log" | head -1 | cut -d: -f1; }   # first log line matching
last_of() { grep -n -- "$1" "$FW_STATE/log" | tail -1 | cut -d: -f1; }
jumps() { cat "$FW_STATE/iptables/output"; }

@test "strict: names are resolved and the chain is complete before OUTPUT uses it" {
  run fw strict
  [ "$status" -eq 0 ]; [[ "$output" == *"strict: allowed 4 addresses"* ]]
  [ "$(jumps)" = SAND_OUT_A ]
  [ "$(last_of getent)" -lt "$(line_of 'iptables -w -N')" ]
  [ "$(last_of 'iptables -w -A SAND_OUT_A -j REJECT')" -lt "$(line_of 'iptables -w -I OUTPUT 1 -j SAND_OUT_A')" ]
  grep -q -- '-A SAND_OUT_A -d 203.0.113.11 -j RETURN' "$FW_STATE/log"
  grep -q -- '-A SAND_OUT_A -d 10.9.0.0/16 -j RETURN' "$FW_STATE/log"
  grep -q -- '--ctdir REPLY' "$FW_STATE/log"
}

@test "re-applying builds the other chain, switches, then removes the old one" {
  fw strict >/dev/null
  : >"$FW_STATE/log"
  run fw nolan
  [ "$status" -eq 0 ]; [ "$(jumps)" = SAND_OUT_B ]
  ! grep -q -- '-F SAND_OUT_A' <(sed -n "1,$(line_of 'iptables -w -I OUTPUT 1 -j SAND_OUT_B')p" "$FW_STATE/log")
  [ "$(line_of 'iptables -w -I OUTPUT 1 -j SAND_OUT_B')" -lt "$(line_of 'iptables -w -D OUTPUT -j SAND_OUT_A')" ]
  ! grep -qx SAND_OUT_A "$FW_STATE/iptables/chains"
  run fw open
  [ "$(jumps)" = SAND_OUT_A ]
}

@test "the single chain of older versions is replaced" {
  mkdir -p "$FW_STATE/iptables"; echo SAND_OUT >"$FW_STATE/iptables/chains"; echo SAND_OUT >"$FW_STATE/iptables/output"
  run fw nolan
  [ "$status" -eq 0 ]; [ "$(jumps)" = SAND_OUT_A ]
  ! grep -qx SAND_OUT "$FW_STATE/iptables/chains"
}

@test "IPv6 is closed except in open mode, the same way" {
  run fw nolan
  [ "$(cat "$FW_STATE/ip6tables/output")" = SAND_OUT_A ]
  grep -q 'ip6tables -w -A SAND_OUT_A -j REJECT' "$FW_STATE/log"
  : >"$FW_STATE/log"
  run "$FW" bogus
  [ "$status" -eq 1 ]; [ ! -s "$FW_STATE/log" ]
}

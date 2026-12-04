# Published ports. PORTS tokens: "3000", "3000-3010", or host:container forms "3100:3000", "3100-3110:3000-3010".
# shellcheck shell=bash

expand_range() { local a="${1%-*}" b="${1#*-}"; seq "$a" "$b"; }
host_part() { if [[ "$1" == *:* ]]; then echo "${1%%:*}"; else echo "$1"; fi; }
ctr_part()  { if [[ "$1" == *:* ]]; then echo "${1#*:}"; else echo "$1"; fi; }

host_ports_of() { local t; for t in $1; do expand_range "$(host_part "$t")"; done; }
ssh_access_on() { [ "${SSH_ACCESS:-no}" = yes ] && [ -n "${SSH_PORT:-}" ]; }
all_host_ports() { host_ports_of "$PORTS"; if ssh_access_on; then echo "$SSH_PORT"; fi; }

range_len() { # "A" or "A-B" -> number of ports, or nothing when out of 1-65535 or reversed
  local a=$((10#${1%-*})) b=$((10#${1#*-}))
  [ "$a" -ge 1 ] && [ "$b" -le 65535 ] && [ "$a" -le "$b" ] && echo $((b - a + 1))
}

valid_ports() { # PORTS string -> 0 if every token is well formed (Docker rejects the rest only at start)
  local t h c re='^[0-9]{1,5}(-[0-9]{1,5})?$'
  for t in $1; do
    h="$(host_part "$t")"; c="$(ctr_part "$t")"
    [[ "$h" =~ $re && "$c" =~ $re ]] || return 1
    h="$(range_len "$h")" && c="$(range_len "$c")" && [ "$h" = "$c" ] || return 1   # host:container ranges match
  done
}

ports_taken_elsewhere() { # host ports configured by other containers + listening on this machine
  local n
  for n in $(instances); do
    [ "$n" = "$NAME" ] && continue
    ( PORTS="" SSH_PORT="" SSH_ACCESS=no
      parse_cfg "$INST_DIR/$n.env" || exit 0   # a damaged file is reported when that container is used
      host_ports_of "$PORTS"
      [ "$SSH_ACCESS" = yes ] && echo "$SSH_PORT"
      true )
  done
  listening_ports
}

offset_ports() { # list offset -> tokens with host ports shifted
  local t off="$2" out=() h c
  for t in $1; do
    c="$(ctr_part "$t")"
    if [ "$off" -eq 0 ]; then out+=("$c"); continue; fi
    if [[ "$c" == *-* ]]; then h="$(( ${c%-*} + off ))-$(( ${c#*-} + off ))"; else h=$(( c + off )); fi
    out+=("$h:$c")
  done
  echo "${out[*]}"
}

suggest_ports() {
  local taken off cand p clash
  taken="$(ports_taken_elsewhere | sort -un)"
  for off in 0 100 200 300 400 500 600 700 800 900; do
    cand="$(offset_ports "$DEFAULT_PORTS" "$off")"; clash=0
    for p in $(host_ports_of "$cand"); do grep -qx "$p" <<<"$taken" && { clash=1; break; }; done
    [ $clash = 0 ] && { echo "$cand"; return; }
  done
  echo "$DEFAULT_PORTS"
}

suggest_ssh_port() {
  local taken p; taken="$(ports_taken_elsewhere | sort -un)"
  for p in $(seq 2222 2299); do grep -qx "$p" <<<"$taken" || { echo "$p"; return; }; done
  echo 2222
}

port_args() {
  local t; for t in $PORTS; do printf -- '-p\n127.0.0.1:%s:%s\n' "$(host_part "$t")" "$(ctr_part "$t")"; done
  if ssh_access_on; then printf -- '-p\n127.0.0.1:%s:2222\n' "$SSH_PORT"; fi
  return 0
}

ctr_ports_csv() {
  { local t; for t in $PORTS; do expand_range "$(ctr_part "$t")"; done; if ssh_access_on; then echo 2222; fi; } | sort -un | paste -sd, -
}

check_ports_free() {
  local busy=() p
  for p in $(all_host_ports); do port_busy "$p" && busy+=("$p"); done
  [ ${#busy[@]} -eq 0 ] || die "Host port(s) already in use: ${busy[*]}. Change ports with 'sand setup -n $NAME' (e.g. 3100-3110:3000-3010)."
}

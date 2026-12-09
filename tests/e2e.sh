#!/usr/bin/env bash
# End-to-end check for one distro: build, create a container without VPN, check the network
# rules, destroy it. Needs Docker with working container networking (CI runners have it).
#   tests/e2e.sh <distro id | image>     e.g. tests/e2e.sh fedora, tests/e2e.sh debian:bookworm
set -euo pipefail
cd "$(dirname "$0")/.."
target="${1:?usage: tests/e2e.sh <distro id | image>}"
export SAND_CONFIG_DIR="${SAND_CONFIG_DIR:-$(mktemp -d)}"
sand=(bin/sand)

image="$target"
row="$(grep -E "^${target}[[:space:]]*\|" image/distros.conf || true)"
if [ -n "$row" ]; then
  repo="$(echo "$row" | cut -d'|' -f3 | xargs)"
  ver="$(echo "$row" | cut -d'|' -f4 | xargs | cut -d' ' -f1)"
  image="$repo:$ver"
fi
name="e2e-$(echo "$target" | tr -c 'a-z0-9' '-' | sed 's/-*$//')"

failed=0
pass() { printf '\033[1;32mPASS\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31mFAIL\033[0m %s\n' "$*"; failed=1; }
lan="sand-e2e-lan-$$"   # a web server on the container's network: stands in for the LAN
cleanup() {
  docker rm -f "$lan" >/dev/null 2>&1 || true
  "${sand[@]}" destroy -n "$name" --yes >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> $image as container $name"
"${sand[@]}" setup -n "$name" --defaults --image "$image"

in_box() { "${sand[@]}" exec -n "$name" -- bash -lc "$1"; }

state="$("${sand[@]}" list --json | python3 -I -c 'import json, sys
print(next((c.get("status", "?") for c in json.load(sys.stdin) if c["name"] == sys.argv[1]), "absent"))' "$name")"
if [ "$state" = running ]; then pass "container is running"; else fail "container is not running ($state)"; fi
if in_box 'curl -fsS -m 20 -o /dev/null https://github.com'; then pass "internet works"; else fail "no internet"; fi
if in_box 'curl -sS -m 5 -o /dev/null http://169.254.169.254/'; then fail "cloud metadata IP reachable (nolan must block it)"; else pass "cloud metadata IP blocked"; fi

# the LAN: reachable from an unfiltered container on the same network, but not from sand's
net="$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}{{end}}' "sand-$name")"
docker run -d --rm --name "$lan" --network "$net" busybox:1.37 \
  sh -c 'echo ok >/tmp/index.html && exec httpd -f -p 8080 -h /tmp' >/dev/null
lan_ip="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$lan")"
lan_blocked() { ! in_box "curl -sS -m 5 -o /dev/null http://$lan_ip:8080/"; }
if docker run --rm --network "$net" busybox:1.37 wget -q -T 5 -O /dev/null "http://$lan_ip:8080/"; then
  pass "LAN test server answers an unfiltered container"
else fail "LAN test server unreachable even without the firewall"; fi
if lan_blocked; then pass "nolan: LAN blocked"; else fail "nolan: LAN reachable"; fi

if in_box 'sudo -n true'; then pass "sudo works"; else fail "sudo does not work"; fi
if in_box 'for c in git mise zellij gh; do command -v $c >/dev/null || { echo "missing $c"; exit 1; }; done'; then pass "core tools present"; else fail "core tools missing"; fi
if in_box 'test -w ~/work'; then pass "work folder is writable"; else fail "work folder not writable"; fi
if in_box 'sand-agent catalog | grep -q "^claude" && sand-agent list >/dev/null'; then pass "sand-agent works"; else fail "sand-agent does not work"; fi
if in_box 'grep -q "nolan" /run/sand/net'; then pass "firewall marker says nolan"; else fail "firewall marker missing or wrong"; fi
if in_box 'test ! -w /run/sand/net && awk '"'"'$2 == "/run/sand" {print $3}'"'"' /proc/mounts | grep -qx tmpfs'; then pass "firewall marker on a root-owned tmpfs"; else fail "firewall marker not on a root-owned tmpfs"; fi

# ── strict: only the allowlist (github.com is in it, example.com isn't) ──
sed -i 's/^NET=.*/NET="strict"/' "$SAND_CONFIG_DIR/instances/$name.env"
"${sand[@]}" firewall -n "$name" >/dev/null 2>&1
if in_box 'curl -fsS -m 20 -o /dev/null https://github.com'; then pass "strict: allowlisted host reachable"; else fail "strict: github.com blocked"; fi
if in_box 'curl -sS -m 8 -o /dev/null https://example.com'; then fail "strict: example.com reachable"; else pass "strict: other hosts blocked"; fi
if in_box 'curl -sS -m 5 -o /dev/null http://169.254.169.254/'; then fail "strict: metadata IP reachable"; else pass "strict: metadata IP blocked"; fi
if lan_blocked; then pass "strict: LAN blocked"; else fail "strict: LAN reachable"; fi
# re-applying keeps it closed, and moves to the other chain
"${sand[@]}" firewall -n "$name" >/dev/null 2>&1
if in_box 'curl -sS -m 8 -o /dev/null https://example.com'; then fail "strict re-applied: example.com reachable"; else pass "strict re-applied: still blocked"; fi

# ── restarted outside sand: the rules are gone with the namespace, sand puts them back ──
docker restart -t 1 "sand-$name" >/dev/null
out="$("${sand[@]}" exec -n "$name" -- true 2>&1)" || true
if [[ "$out" == *"started without its firewall"* ]]; then pass "restart outside sand detected"; else fail "restart outside sand not detected: $out"; fi
if in_box 'curl -sS -m 8 -o /dev/null https://example.com'; then fail "after restart: example.com reachable"; else pass "after restart: strict applied again"; fi

if "${sand[@]}" destroy -n "$name" --yes >/dev/null; then pass "destroyed"; else fail "destroy failed"; fi
if [ ! -f "$SAND_CONFIG_DIR/instances/$name.env" ]; then pass "settings removed"; else fail "settings left behind"; fi
exit $failed

#!/usr/bin/env bash
# End-to-end check for one distro: build, create a container without VPN, check the network
# rules, destroy it. Needs Docker with working container networking (CI runners have it).
#   tests/e2e.sh <distro id | image>     e.g. tests/e2e.sh fedora, tests/e2e.sh alpine:3.24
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
cleanup() { "${sand[@]}" destroy -n "$name" --yes >/dev/null 2>&1 || true; }
trap cleanup EXIT

echo "==> $image as container $name"
"${sand[@]}" setup -n "$name" --defaults --image "$image"

in_box() { "${sand[@]}" exec -n "$name" -- bash -lc "$1"; }

state="$("${sand[@]}" list --json | python3 -I -c 'import json, sys
print(next((c.get("status", "?") for c in json.load(sys.stdin) if c["name"] == sys.argv[1]), "absent"))' "$name")"
if [ "$state" = running ]; then pass "container is running"; else fail "container is not running ($state)"; fi
if in_box 'curl -fsS -m 20 -o /dev/null https://github.com'; then pass "internet works"; else fail "no internet"; fi
if in_box 'curl -sS -m 5 -o /dev/null http://169.254.169.254/'; then fail "cloud metadata IP reachable (nolan must block it)"; else pass "cloud metadata IP blocked"; fi
if in_box 'sudo -n true'; then pass "sudo works"; else fail "sudo does not work"; fi
if in_box 'for c in git mise zellij gh; do command -v $c >/dev/null || { echo "missing $c"; exit 1; }; done'; then pass "core tools present"; else fail "core tools missing"; fi
if in_box 'test -w ~/work'; then pass "work folder is writable"; else fail "work folder not writable"; fi

if "${sand[@]}" destroy -n "$name" --yes >/dev/null; then pass "destroyed"; else fail "destroy failed"; fi
if [ ! -f "$SAND_CONFIG_DIR/instances/$name.env" ]; then pass "settings removed"; else fail "settings left behind"; fi
exit $failed

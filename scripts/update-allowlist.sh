#!/usr/bin/env bash
# Refresh GitHub's IPv4 ranges in config/allowlist.txt from https://api.github.com/meta (web, api
# and git). github.com answers with a different regional address almost every lookup, so its name
# alone isn't enough in strict mode. Run before a release; review the diff.
#   scripts/update-allowlist.sh
set -euo pipefail
cd "$(dirname "$0")/.."
f=config/allowlist.txt
curl -fsS --max-time 30 https://api.github.com/meta | python3 -I -c '
import ipaddress, json, sys
meta = json.load(sys.stdin)
path = sys.argv[1]
begin, end = "# >>> github ranges (scripts/update-allowlist.sh)", "# <<< github ranges"
nets = {ipaddress.ip_network(c) for k in ("web", "api", "git") for c in meta[k] if ":" not in c}
block = [begin] + [str(n) for n in sorted(nets)] + [end]
lines = open(path).read().splitlines()
if begin in lines:
    i, j = lines.index(begin), lines.index(end)
    lines[i:j + 1] = block
else:
    sys.exit(path + ": no \"" + begin + "\" line to replace")
open(path, "w").write("\n".join(lines) + "\n")
print(path + ": " + str(len(nets)) + " GitHub ranges", file=sys.stderr)
' "$f"

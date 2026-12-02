#!/usr/bin/env bash
# (Re)write DIR/SHA256SUMS for every release file in DIR (signatures and SHA256SUMS itself excluded).
set -euo pipefail
dir="${1:-dist}"
cd "$dir"
find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name 'SHA256SUMS.asc' ! -name '*.sig' -printf '%f\n' | LC_ALL=C sort \
  | xargs -r sha256sum >SHA256SUMS

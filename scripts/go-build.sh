#!/usr/bin/env bash
# Static Go binaries into dist/go/, one per OS/architecture with a driver (sand-linux-amd64,
# sand-linux-arm64). Nothing publishes them yet (Go migration phase 0, issue #9).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist/go
for target in linux/amd64 linux/arm64; do
  out="dist/go/sand-${target%/*}-${target#*/}"
  CGO_ENABLED=0 GOOS="${target%/*}" GOARCH="${target#*/}" go build -trimpath -ldflags='-s -w' -o "$out" ./cmd/sand
  echo "built $out"
done

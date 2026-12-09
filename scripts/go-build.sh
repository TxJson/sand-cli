#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p dist/go

for target in linux/amd64 linux/arm64; do
  os="${target%/*}"
  arch="${target#*/}"
  out="dist/go/sand-$os-$arch"

  CGO_ENABLED=0 GOOS="$os" GOARCH="$arch" go build -trimpath -ldflags='-s -w' -o "$out" ./cmd/sand
  echo "built $out"
done

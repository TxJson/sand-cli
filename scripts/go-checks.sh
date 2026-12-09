#!/usr/bin/env bash
# Go checks: vet, tests, golangci-lint (depguard import rules in .golangci.yml), plus the
# migration's boundaries (issue #8): an OS-neutral core, and one OS driver per binary.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v golangci-lint >/dev/null || {
  echo "✗ needs golangci-lint v2: go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@v2.13.2" >&2; exit 1; }

go vet ./...
go test ./...
golangci-lint run ./...

for os in darwin windows; do
  GOOS=$os go build ./internal/core/... ./internal/containers/... \
    || { echo "✗ internal/core or internal/containers doesn't build for $os: OS-specific code belongs in a driver" >&2; exit 1; }
done

mod="$(go list -m)"
got="$(GOOS=linux go list -deps ./cmd/sand | grep "^$mod/internal/drivers/" | sort | xargs)"
want="$mod/internal/drivers/linux $mod/internal/drivers/posix"
[ "$got" = "$want" ] || { echo "✗ the Linux binary must contain only the Linux driver (and posix), got: $got" >&2; exit 1; }
echo "✓ go: vet, tests, lint, OS-neutral core, one driver per binary"

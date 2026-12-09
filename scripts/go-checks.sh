#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

fail() {
  echo "✗ $*" >&2
  exit 1
}

golangci_lint_package="github.com/golangci/golangci-lint/v2/cmd/golangci-lint@v2.13.2"
if ! command -v golangci-lint >/dev/null; then
  fail "needs golangci-lint v2: go install $golangci_lint_package"
fi

go vet ./...
go test ./...
golangci-lint run ./...

for os in darwin windows; do
  if ! GOOS=$os go build ./internal/core/...; then
    fail "internal/core doesn't build for $os: OS-specific code belongs in a driver"
  fi
done

module="$(go list -m)"
drivers_in_binary="$(
  GOOS=linux go list -deps ./cmd/sand |
    grep "^$module/internal/drivers/" |
    sort |
    xargs
)"
expected="$module/internal/drivers/linux $module/internal/drivers/posix"

if [ "$drivers_in_binary" != "$expected" ]; then
  fail "the Linux binary must contain only the Linux driver (and posix), got: $drivers_in_binary"
fi

echo "✓ go: vet, tests, lint, OS-neutral core, one driver per binary"

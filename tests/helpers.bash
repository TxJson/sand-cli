# Shared setup for the bats tests: an isolated config dir, a fake docker, and a way to
# load bin/sand's functions without running a command.
REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
# the sand the tests run from outside; SAND_BIN=build/sand (relative to the repo) tests the Go binary
SAND="$REPO_ROOT/${SAND_BIN:-bin/sand}"

common_setup() {
  export SAND_CONFIG_DIR="$BATS_TEST_TMPDIR/config"
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"; mkdir -p "$XDG_RUNTIME_DIR"
  export FAKE_DOCKER_LOG="$BATS_TEST_TMPDIR/docker.log"
  export PATH="$REPO_ROOT/tests/bin:$PATH"
  export NO_COLOR=1
  unset SAND_SECRET_STORE SAND_SECRET_PASSPHRASE
}

# run a snippet with bin/sand's functions loaded
sand_eval() { bash -c 'set -euo pipefail; source "$1"; trap - EXIT; shift; eval "$*"' _ "$REPO_ROOT/bin/sand" "$@"; }

make_instance() { # name [KEY=value...]
  local name="$1"; shift
  mkdir -p "$SAND_CONFIG_DIR/instances"
  { echo 'BASE_IMAGE="ubuntu:26.04"'; echo 'FAMILY="apt"'; echo 'PORTS="3000"'; printf '%s\n' "$@"; } >"$SAND_CONFIG_DIR/instances/$name.env"
}

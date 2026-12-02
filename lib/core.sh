# Core: paths, output, settings files, instance names, small cross-platform helpers.
# shellcheck shell=bash

SAND_REPO="${SAND_REPO:-TxJson/sand-cli}"
SAND_VERSION="$(cat "$ROOT/VERSION" 2>/dev/null || echo 0.0.0-dev)"
CONFIG_DIR="${SAND_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/sand}"
INST_DIR="$CONFIG_DIR/instances"
SECRETS_DIR="$CONFIG_DIR/secrets"
USER_FAMILIES_DIR="$CONFIG_DIR/families"
USER_ALLOWLIST="$CONFIG_DIR/allowlist.txt"
DEFAULT_ALLOWLIST="$ROOT/config/allowlist.txt"
DISTROS_FILE="$ROOT/image/distros.conf"
AGENT_SCRIPT="$ROOT/image/rootfs/usr/local/bin/sand-agent"
GLUETUN_IMAGE="qmcgaw/gluetun:v3.41.3"
DEFAULT_PORTS="3000-3010 4000 5000 5173 8000 8080 8888"
DEFAULT_IMAGE="ubuntu:26.04"

NETS=(nolan strict open)
declare -A NET_DESC=(
  [nolan]="internet yes · LAN, host machine & cloud-metadata blocked (recommended)"
  [strict]="only domains in the allowlist (best for autonomous/YOLO agents)"
  [open]="unrestricted network access"
)

# ───────────────────────────── output ─────────────────────────────
info() { printf '\e[1;34m==>\e[0m %s\n' "$*"; }
ok()   { printf '\e[1;32m✓\e[0m %s\n' "$*"; }
warn() { printf '\e[1;33m!\e[0m %s\n' "$*" >&2; }
die()  { printf '\e[1;31m✗\e[0m %s\n' "$*" >&2; exit 1; }
is_tty() { [ -t 0 ] && [ -t 1 ]; }

# ───────────────────────────── who runs sand ─────────────────────────────
DOCKER_SOCK="/var/run/docker.sock"
docker_group_hint() { echo "add yourself to the docker group: sudo usermod -aG docker ${1:-\$USER}, then log out and back in"; }

refuse_sudo() { # under sudo, $HOME is root's: settings, secrets and ~ paths would all be root's
  [ -n "${SUDO_USER:-}" ] && [ "$(id -u)" = 0 ] && [ "${SAND_ALLOW_ROOT:-}" != 1 ] || return 0
  die "Run sand as yourself, without sudo: under sudo it uses root's settings and home ($HOME). If Docker says permission denied, $(docker_group_hint "$SUDO_USER"). (SAND_ALLOW_ROOT=1 runs as root anyway)"
}

check_docker_access() { # Docker's own error on a socket we can't open doesn't say what to do (and tempts sudo)
  [ -z "${DOCKER_HOST:-}" ] && [ -e "$DOCKER_SOCK" ] && [ ! -w "$DOCKER_SOCK" ] || return 0
  docker info >/dev/null 2>&1 && return 0   # another context or a wrapper reaches Docker anyway
  die "No permission to use Docker ($DOCKER_SOCK). Don't run sand with sudo: $(docker_group_hint)"
}

# ───────────────────────────── portability (Linux, macOS, WSL) ─────────────────────────────
is_macos() { [ "$(uname -s)" = Darwin ]; }
is_wsl()   { [ -n "${WSL_DISTRO_NAME:-}" ]; }

sha256() { # stdin -> hex digest
  if command -v sha256sum >/dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi
}

realpath_f() { # path -> absolute path with symlinks resolved (readlink -f is missing on old macOS)
  if readlink -f / >/dev/null 2>&1; then readlink -f "$1"; else
    local p="$1" d; while [ -L "$p" ]; do d="$(cd "$(dirname "$p")" && pwd)"; p="$(readlink "$p")"; [[ "$p" = /* ]] || p="$d/$p"; done
    echo "$(cd "$(dirname "$p")" && pwd)/$(basename "$p")"
  fi
}

listening_ports() { # TCP ports something listens on, one per line
  if command -v ss >/dev/null; then ss -Hltn 2>/dev/null | awk '{print $4}' | sed 's/.*://'
  elif command -v lsof >/dev/null; then lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 {print $9}' | sed 's/.*://'
  fi
  return 0
}

port_busy() { listening_ports | grep -qx "$1"; }

# ───────────────────────────── instance names & resources ─────────────────────────────
cname() { echo "sand-$NAME"; }          # agent container
vname() { echo "sand-$NAME-home"; }     # home volume
nname() { echo "sand-$NAME-net"; }      # network (no-VPN containers)
gname() { echo "sand-$NAME-vpn"; }      # VPN gateway
cfg_file() { echo "$INST_DIR/$NAME.env"; }
use_vpn() { [ -n "$VPN" ]; }
valid_name() { [[ "$1" =~ ^[a-z0-9][a-z0-9_.-]{0,40}$ ]]; }

instances() { # names of configured containers
  local f; for f in "$INST_DIR"/*.env; do [ -e "$f" ] && basename "$f" .env; done | sort
}

ctr_state() { # container -> running|exited|...|absent (never prints an empty line)
  local s; s="$(docker container inspect -f '{{.State.Status}}' "$1" 2>/dev/null)" || s=""
  echo "${s:-absent}"
}
exists()  { [ "$(ctr_state "$(cname)")" != absent ]; }
running() { [ "$(ctr_state "$(cname)")" = running ]; }
gw_running() { [ "$(ctr_state "$(gname)")" = running ]; }

allowlist_file() { if [ -f "$USER_ALLOWLIST" ]; then echo "$USER_ALLOWLIST"; else echo "$DEFAULT_ALLOWLIST"; fi; }

# ───────────────────────────── settings ─────────────────────────────
# Non-secret settings only. Secrets (VPN keys, passwords) live in the secret store, see secrets.sh.
CFG_KEYS=(BASE_IMAGE FAMILY NET GPU SUDO AGENTS PORTS CPUS MEMORY VPN VPN_TYPE VPN_COUNTRIES WG_ADDRESSES
          SECRET_STORE SECRET_KEYS IMAGE SSH_ACCESS SSH_PORT)

load_cfg() {
  BASE_IMAGE="$DEFAULT_IMAGE" FAMILY=apt NET=nolan GPU=no SUDO=yes AGENTS="" PORTS="" CPUS=4 MEMORY=8g
  VPN="" VPN_TYPE=wireguard VPN_COUNTRIES="" WG_ADDRESSES="" SECRET_STORE="" SECRET_KEYS="" IMAGE="" SSH_ACCESS=no SSH_PORT=""
  CONFIGURED=0
  if [ -f "$(cfg_file)" ]; then
    # shellcheck disable=SC1090
    . "$(cfg_file)"; CONFIGURED=1
  fi
}

save_cfg() {
  mkdir -p "$INST_DIR"; chmod 700 "$CONFIG_DIR" "$INST_DIR" 2>/dev/null || true
  local k v
  { echo "# sand container '$NAME'. Change with: sand setup -n $NAME"
    for k in "${CFG_KEYS[@]}"; do
      v="${!k}"; v="${v//\\/\\\\}"; v="${v//\"/\\\"}"; v="${v//\$/\\\$}"; v="${v//\`/\\\`}"
      printf '%s="%s"\n' "$k" "$v"
    done
  } >"$(cfg_file)"
}

require_cfg() {
  load_cfg
  [ "$CONFIGURED" = 1 ] || die "No container named '$NAME'. Create it with: sand setup -n $NAME"
}

# Pick the instance: explicit -n NAME, the only one that exists, or ask.
resolve_name() {
  [ -n "${NAME:-}" ] && { valid_name "$NAME" || die "Invalid name '$NAME' (use a-z, 0-9, . _ -)"; return; }
  local -a list; mapfile -t list < <(instances)
  case ${#list[@]} in
    0) die "No containers yet. Create one with: sand setup" ;;
    1) NAME="${list[0]}" ;;
    *) is_tty || die "Several containers exist (${list[*]}); pick one with -n <name>"
       ui_select "Which container?" 0 "${list[@]}"; NAME="${list[$UI_INDEX]}" ;;
  esac
}

agent_catalog() { # name<TAB>description, parsed from the in-image script (single source of truth)
  sed -n "/^CATALOG=\$(cat <<'CAT'/,/^CAT\$/p" "$AGENT_SCRIPT" | sed '1d;$d' | awk -F'|' '{print $1 "\t" $2}'
}

gpu_available() { docker info --format '{{json .Runtimes}}' 2>/dev/null | grep -q nvidia; }

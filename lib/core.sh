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
# pinned by digest: the gateway sees the VPN credentials (refresh: hub.docker.com/v2/repositories/qmcgaw/gluetun/tags/<tag>)
GLUETUN_IMAGE="qmcgaw/gluetun:v3.41.3@sha256:fa19cc76b2af13d57a8d3dc3066f2ada061b1c761b8aecf989b3877c0486e027"
DEFAULT_PORTS="3000-3010 4000 5000 5173 8000 8080 8888"
DEFAULT_IMAGE="ubuntu:26.04"

NETS=(nolan strict open)
declare -A NET_DESC=(
  [nolan]="internet yes · LAN, host machine & cloud-metadata blocked (recommended)"
  [strict]="only domains in the allowlist (best for autonomous/YOLO agents)"
  [open]="unrestricted network access"
)

# ───────────────────────────── shared state ─────────────────────────────
# Variables that functions use to hand results to each other, in one list. The settings of the
# selected container (BASE_IMAGE, NET, AGENTS, ... see CFG_KEYS) are globals too, set by load_cfg.
#   NAME                the selected container (-n, or the only one)      cli.sh, resolve_name
#   CMD, CMD_ARGS       the command being run and its arguments            cli.sh parse_command_line
#   YES                 "--yes" when -y/--yes was given                    commands.sh yes_flag
#   CONFIGURED          1 when NAME has a settings file                    load_cfg
#   CFG_ERROR           why parse_cfg/cfg_invalid rejected a file          parse_cfg, cfg_invalid
#   CTR_STATE           running | exited | ... | absent                    ctr_state
#   LOCK_FD             fd of the per-container lock while held            lock_instance
#   FIREWALL_RELAXED    1 while strict is relaxed to nolan (sand update)   container.sh
#   RESTART_ON_EXIT     1 while export has stopped a running container     bundle.sh
#   VPN_SECRETS_CHANGED 1 when setup took new VPN credentials              vpn.sh
#   SETUP_INTERACTIVE   1 when setup asks questions                        setup.sh (also SETUP_*)
#   UI_INDEX, UI_VALUE, UI_CHECKED   the answer to the last ui_* prompt    ui.sh
#   TMP_DIRS, ERR_REPORTED           cleanup and error reporting           bin/sand
NAME="" YES="" CONFIGURED=0 CFG_ERROR="" CTR_STATE="" SETUP_INTERACTIVE=0

# ───────────────────────────── output ─────────────────────────────
# Progress and status (info, ok, warn, die) go to stderr, so stdout carries only a command's
# data (sand list, sand ports, sand version...) and can be piped. Colour only on a terminal,
# and never with NO_COLOR set (https://no-color.org).
colour_ok() { [ -z "${NO_COLOR:-}" ] && [ -t "$1" ]; }   # fd -> 0 when it is a terminal and NO_COLOR is unset
C_INFO="" C_OK="" C_WARN="" C_ERR="" C_BOLD="" C_OFF=""
if colour_ok 2; then C_INFO=$'\e[1;34m' C_OK=$'\e[1;32m' C_WARN=$'\e[1;33m' C_ERR=$'\e[1;31m' C_BOLD=$'\e[1m' C_OFF=$'\e[0m'; fi
info() { printf '%s==>%s %s\n' "$C_INFO" "$C_OFF" "$*" >&2; }
ok()   { printf '%s✓%s %s\n' "$C_OK" "$C_OFF" "$*" >&2; }
warn() { printf '%s!%s %s\n' "$C_WARN" "$C_OFF" "$*" >&2; }
die()  { printf '%s✗%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2; exit 1; }
is_tty() { [ -t 0 ] && [ -t 1 ]; }

# ───────────────────────────── who runs sand ─────────────────────────────
DOCKER_SOCK="/var/run/docker.sock"
docker_group_hint() { echo "add yourself to the docker group: sudo usermod -aG docker ${1:-\$USER}, then log out and back in"; }

refuse_sudo() { # under sudo, $HOME is root's: settings, secrets and ~ paths would all be root's
  [ -n "${SUDO_USER:-}" ] && [ "$(id -u)" = 0 ] && [ "${SAND_ALLOW_ROOT:-}" != 1 ] || return 0
  die "Run sand as yourself, without sudo: under sudo it uses root's settings and home ($HOME). If Docker says permission denied, $(docker_group_hint "$SUDO_USER"). (SAND_ALLOW_ROOT=1 runs as root anyway)"
}

check_docker_access() { # Docker's own errors don't say what to do (and a socket error tempts sudo)
  command -v docker >/dev/null \
    || die "Docker is not installed (no 'docker' command). sand needs Docker Engine (Linux), Docker Desktop or OrbStack (macOS), or Docker Desktop with WSL integration (Windows)."
  local err
  err="$(docker info --format '{{.ServerVersion}}' 2>&1 >/dev/null)" && return 0
  if [ -z "${DOCKER_HOST:-}" ] && [ -e "$DOCKER_SOCK" ] && [ ! -w "$DOCKER_SOCK" ]; then
    die "No permission to use Docker ($DOCKER_SOCK). Don't run sand with sudo: $(docker_group_hint)"
  fi
  die "Docker is not running, or sand can't reach it. Start Docker (Docker Desktop: open the app; Linux: sudo systemctl start docker) and try again. Docker said: $(tail -1 <<<"$err")"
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

ctr_state() { # container -> sets CTR_STATE to running|exited|...|absent
  # Runs in the caller's shell (not in $(...)), so a Docker error stops sand here.
  local s
  if s="$(docker container inspect -f '{{.State.Status}}' "$1" 2>&1)"; then CTR_STATE="${s:-absent}"; return 0; fi
  # "absent" only when Docker says so: any other error must not look like a missing container
  case "${s,,}" in *"no such"*) CTR_STATE=absent; return 0 ;; esac
  die "Docker didn't answer about $1: $(tail -1 <<<"$s")"
}
ctr_exists()  { ctr_state "$1"; [ "$CTR_STATE" != absent ]; }
ctr_running() { ctr_state "$1"; [ "$CTR_STATE" = running ]; }
exists()  { ctr_exists "$(cname)"; }
running() { ctr_running "$(cname)"; }
gw_running() { ctr_running "$(gname)"; }

allowlist_file() { if [ -f "$USER_ALLOWLIST" ]; then echo "$USER_ALLOWLIST"; else echo "$DEFAULT_ALLOWLIST"; fi; }

# ───────────────────────────── settings ─────────────────────────────
# Non-secret settings only. Secrets (VPN keys, passwords) live in the secret store, see secrets.sh.
CFG_KEYS=(BASE_IMAGE FAMILY NET GPU SUDO AGENTS PORTS CPUS MEMORY VPN VPN_TYPE VPN_COUNTRIES WG_ADDRESSES
          SECRET_STORE SECRET_KEYS IMAGE SSH_ACCESS SSH_PORT)

cfg_defaults() {
  BASE_IMAGE="$DEFAULT_IMAGE" FAMILY=apt NET=nolan GPU=no SUDO=yes AGENTS="" PORTS="" CPUS=4 MEMORY=8g
  VPN="" VPN_TYPE=wireguard VPN_COUNTRIES="" WG_ADDRESSES="" SECRET_STORE="" SECRET_KEYS="" IMAGE="" SSH_ACCESS=no SSH_PORT=""
}

is_cfg_key() { local k; for k in "${CFG_KEYS[@]}"; do [ "$k" = "$1" ] && return 0; done; return 1; }

# Settings files are data, never code: they are not sourced, because a settings file can come
# from someone else (a bundle from `sand import`). Only KEY="value" lines with a known KEY are
# accepted; values are unescaped the way save_cfg escapes them (\\ \" \$ \`).
# Sets the keys it reads (callers set defaults first). On a bad file: CFG_ERROR, return 1.
parse_cfg() { # file
  local line key val out n=0 re='^([A-Z_]+)="(.*)"$'
  CFG_ERROR=""
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
    if ! [[ "$line" =~ $re ]]; then
      CFG_ERROR="line $n is not KEY=\"value\""
      return 1
    fi
    key="${BASH_REMATCH[1]}"
    val="${BASH_REMATCH[2]}"
    if ! is_cfg_key "$key"; then
      CFG_ERROR="unknown setting '$key' on line $n"
      return 1
    fi
    out=""
    while [[ "$val" == *\\* ]]; do
      out+="${val%%\\*}"
      val="${val#*\\}"
      out+="${val:0:1}"
      val="${val:1}"
    done
    printf -v "$key" '%s' "$out$val"
  done <"$1"
  CFG_ERROR="$(cfg_invalid)"
  [ -z "$CFG_ERROR" ]
}

SECRET_KEY_NAMES="WIREGUARD_PRIVATE_KEY WIREGUARD_PRESHARED_KEY OPENVPN_USER OPENVPN_PASSWORD WG_CONF"
IMAGE_RE='^[A-Za-z0-9][A-Za-z0-9._/:@-]*$'

cfg_invalid() { # prints what is wrong with the current settings (nothing when they are valid)
  local k
  case "$NET" in nolan|strict|open) ;; *) echo "NET must be nolan, strict or open"; return ;; esac
  for k in GPU SUDO SSH_ACCESS; do
    case "${!k}" in yes|no) ;; *) echo "$k must be yes or no"; return ;; esac
  done
  valid_ports "$PORTS" || { echo "PORTS is not a list of ports"; return; }
  [[ "$SSH_PORT" =~ ^[0-9]{0,5}$ ]] && { [ -z "$SSH_PORT" ] || range_len "$SSH_PORT" >/dev/null; } \
    || { echo "SSH_PORT is not a port"; return; }
  [[ "$CPUS" =~ ^([0-9]+(\.[0-9]+)?)?$ ]] || { echo "CPUS is not a number"; return; }
  [[ "$MEMORY" =~ ^([0-9]+(\.[0-9]+)?[bkmgBKMG]?)?$ ]] || { echo "MEMORY is not a size like 8g"; return; }
  [[ "$BASE_IMAGE" =~ $IMAGE_RE ]] || { echo "BASE_IMAGE is not an image name"; return; }
  [ -z "$IMAGE" ] || [[ "$IMAGE" =~ $IMAGE_RE ]] || { echo "IMAGE is not an image name"; return; }
  [[ "$FAMILY" =~ ^[a-z0-9][a-z0-9_.-]*$ ]] || { echo "FAMILY is not a family name"; return; }
  [[ "$AGENTS" =~ ^[a-z0-9\ -]*$ ]] || { echo "AGENTS is not a list of agent names"; return; }
  [ -z "$VPN" ] || vpn_provider_known "$VPN" || { echo "VPN '$VPN' is not a known provider"; return; }
  case "$VPN_TYPE" in wireguard|openvpn) ;; *) echo "VPN_TYPE must be wireguard or openvpn"; return ;; esac
  [[ "$VPN_COUNTRIES" != *[[:cntrl:]]* ]] || { echo "VPN_COUNTRIES contains control characters"; return; }
  [[ "$WG_ADDRESSES" =~ ^[0-9a-fA-F.:/,]*$ ]] || { echo "WG_ADDRESSES is not a list of addresses"; return; }
  case "$SECRET_STORE" in ""|secret-tool|keychain|dpapi|passphrase|plain) ;; *) echo "SECRET_STORE is unknown"; return ;; esac
  for k in $SECRET_KEYS; do
    is_secret_key "$k" || { echo "SECRET_KEYS has an unknown key '$k'"; return; }
  done
}

is_secret_key() { [[ " $SECRET_KEY_NAMES " == *" $1 "* ]]; }

# Loads $NAME's settings (defaults when there is no file). A file that can't be read as
# settings stops sand: it must never be acted on half-understood.
load_cfg() {
  cfg_defaults
  CONFIGURED=0
  [ -f "$(cfg_file)" ] || return 0
  if ! parse_cfg "$(cfg_file)"; then
    die "The settings of '$NAME' ($(cfg_file)) are damaged: $CFG_ERROR. Fix the file, or remove it and run: sand setup -n $NAME"
  fi
  CONFIGURED=1
}

save_cfg() {
  mkdir -p "$INST_DIR"; chmod 700 "$CONFIG_DIR" "$INST_DIR" 2>/dev/null || true
  local k v f bad; f="$(cfg_file)"
  bad="$(cfg_invalid)"; [ -z "$bad" ] || die "Not saving the settings of '$NAME': $bad"
  { echo "# sand container '$NAME'. Change with: sand setup -n $NAME"
    for k in "${CFG_KEYS[@]}"; do
      v="${!k}"; v="${v//\\/\\\\}"; v="${v//\"/\\\"}"; v="${v//\$/\\\$}"; v="${v//\`/\\\`}"
      printf '%s="%s"\n' "$k" "$v"
    done
  } >"$f.tmp"
  mv "$f.tmp" "$f"   # whole file or nothing, even if sand is interrupted
}

# One sand command at a time changes a container: a second one waits. (Without flock, e.g. on
# macOS, there is no lock.) Released by unlock_instance, or when sand exits.
LOCK_FD=""
lock_instance() {
  [ -z "$LOCK_FD" ] || return 0
  command -v flock >/dev/null || return 0
  mkdir -p "$CONFIG_DIR/locks"
  exec {LOCK_FD}>"$CONFIG_DIR/locks/$NAME.lock"
  if ! flock -n "$LOCK_FD"; then
    info "Waiting for another sand command working on '$NAME'…"
    flock "$LOCK_FD"
  fi
}
unlock_instance() { [ -z "$LOCK_FD" ] || { exec {LOCK_FD}>&-; LOCK_FD=""; }; }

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

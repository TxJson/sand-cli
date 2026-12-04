# Command line: the command table, argument parsing, help and usage errors.
# shellcheck shell=bash

# One line per command: name ; aliases ; arguments ; summary ; help group
# The table drives dispatch (cmd_<name> with - as _), `sand help`, `sand <cmd> --help` and
# shell completion. A command whose arguments field is empty takes no arguments: main refuses
# any. "@DISTROS@" in a summary is replaced by the distro ids from image/distros.conf.
COMMANDS=(
  "setup;;[--image IMG] [--defaults] [--insecure-plain-secrets];create or reconfigure a container (interactive);Containers"
  "list;ls status;[--json | -q];show all containers;Containers"
  "up;start;;start (VPN → container → firewall);Containers"
  "down;stop;;stop;Containers"
  "rebuild;;[--image IMG] [-y];rebuild the image from scratch, recreate the container, keep home;Containers"
  "wipe;;[-y];DELETE everything in the container and recreate it fresh;Containers"
  "destroy;;[-y];DELETE the container, its home, settings and VPN credentials;Containers"
  "tui;;;zellij dashboard (agent launcher, shell, monitor);Use"
  "shell;;;plain bash shell inside;Use"
  "exec;;[--] CMD [ARGS...];run a command inside;Use"
  "code;;[--editor E] [DIR];open VS Code, VSCodium, Cursor or Zed connected over SSH (default ~/work);Use"
  "ports;;;browser URLs for published ports;Use"
  "cp-in;;SRC [DEST];copy host → container (DEST under ~, default work);Use"
  "cp-out;;SRC [DEST];copy container → host (DEST default .);Use"
  "firewall;;;re-apply the firewall (refreshes strict allowlist IPs);Network & VPN"
  "vpn;;;VPN status, exit location, where credentials are stored;Network & VPN"
  "vpn-test;vpn-ping;[HOST...];ping/DNS/HTTPS through the tunnel;Network & VPN"
  "vpn-logs;;;follow the VPN gateway's logs;Network & VPN"
  "update;;;update agents and mise tools;Agents & tools"
  "export;;[FILE] [options];save a container (settings, home, system, VPN) as a bundle;Backup"
  "import;;FILE [--passphrase-file F];recreate a container from a bundle (e.g. on another computer);Backup"
  "build;;[DISTRO | IMAGE] [--fresh];pre-build an image (distro ids: @DISTROS@);Images"
  "version;--version -V;;print the version;This tool"
  "self-update;upgrade;[VERSION] [--force];update sand-cli the way it was installed;This tool"
  "uninstall;;[--purge] [-y];remove sand-cli (--purge: also every container, image and setting);This tool"
  "help;-h --help;[COMMAND];this help, or a command's;This tool"
)
CMD=""   # the command being run (its table name), for usage messages

command_field() { # name field# (1 name, 2 aliases, 3 arguments, 4 summary, 5 group)
  local row; for row in "${COMMANDS[@]}"; do
    [ "${row%%;*}" = "$1" ] && { cut -d';' -f"$2" <<<"$row"; return 0; }
  done
  return 1
}

command_names() { local row; for row in "${COMMANDS[@]}"; do echo "${row%%;*}"; done; }

canonical_cmd() { # name or alias -> table name (fails for unknown commands)
  local row name aliases a
  for row in "${COMMANDS[@]}"; do
    IFS=';' read -r name aliases _ <<<"$row"
    [ "$1" = "$name" ] && { echo "$name"; return 0; }
    for a in $aliases; do [ "$1" = "$a" ] && { echo "$name"; return 0; }; done
  done
  return 1
}

takes_name() { case "$1" in list|build|version|self-update|uninstall|completion|help) return 1 ;; esac; }

usage_line() { # name -> "sand name [-n NAME] args"
  local args; args="$(command_field "$1" 3)"
  printf 'sand %s%s%s\n' "$1" "$(takes_name "$1" && echo ' [-n NAME]')" "${args:+ $args}"
}

# A mistake in how a command was called: say what, show its usage, exit 2.
usage_error() {
  printf '%s✗%s %s\n' "$C_ERR" "$C_OFF" "$*" >&2
  [ -z "$CMD" ] || printf 'usage: %s   (more: sand %s --help)\n' "$(usage_line "$CMD")" "$CMD" >&2
  exit 2
}

# Checks positional arguments: no options (unless after --), between min and max of them.
# Sets ARGS to them. max "" = no limit.
positional() { # min max args...
  local min="$1" max="$2" dd=0; shift 2
  ARGS=()
  while [ $# -gt 0 ]; do
    if [ $dd = 0 ]; then
      case "$1" in
        --) dd=1; shift; continue ;;
        -?*) usage_error "Unknown option: $1" ;;
      esac
    fi
    ARGS+=("$1"); shift
  done
  [ ${#ARGS[@]} -ge "$min" ] || usage_error "Missing argument"
  [ -z "$max" ] || [ ${#ARGS[@]} -le "$max" ] || usage_error "Too many arguments: ${ARGS[*]:$max}"
}

distro_ids() { distro_rows | cut -d'|' -f1 | paste -sd' ' -; }

cmd_help() { # [command]
  positional 0 1 "$@"
  if [ ${#ARGS[@]} = 1 ]; then
    local c; c="$(canonical_cmd "${ARGS[0]}")" || usage_error "Unknown command '${ARGS[0]}'"
    command_help "$c"; return
  fi
  local b=$'\e[1m' d=$'\e[2m' r=$'\e[0m' row name aliases args summary group last="" left also a
  colour_ok 1 || { b="" d="" r=""; }
  printf '%ssand%s %s: one isolated container per project for AI coding agents\n\n' "$b" "$r" "$SAND_VERSION"
  printf '%susage:%s sand <command> [-n NAME] [args]     %s(-n can be left out when only one container exists)%s\n' "$b" "$r" "$d" "$r"
  for row in "${COMMANDS[@]}"; do
    IFS=';' read -r name aliases args summary group <<<"$row"
    [ "$group" = "$last" ] || { printf '\n%s%s%s\n' "$b" "$group" "$r"; last="$group"; }
    left="$name${args:+ $args}"
    summary="${summary//@DISTROS@/$(distro_ids)}"
    also=""; for a in $aliases; do [[ "$a" == -* ]] || also+="${also:+, }$a"; done
    [ -z "$also" ] || summary+=" (also: $also)"
    if [ ${#left} -gt 34 ]; then printf '  %s\n  %-34s %s\n' "$left" "" "$summary"
    else printf '  %-34s %s\n' "$left" "$summary"; fi
  done
  printf '\n%sMore about a command: sand <command> --help · exit status: 0 ok, 1 failed, 2 usage error, 130 cancelled%s\n' "$d" "$r"
  printf '%sSettings: %s · strict allowlist: %s%s\n' "$d" "$CONFIG_DIR" "$(allowlist_file)" "$r"
}

command_help() { # name: usage, summary, aliases, then the command's own details (help_<name>) if any
  local aliases summary fn="help_${1//-/_}"
  aliases="$(command_field "$1" 2)"; summary="$(command_field "$1" 4)"
  echo "usage: $(usage_line "$1")"
  echo
  echo "${summary//@DISTROS@/$(distro_ids)}"
  [ -z "$aliases" ] || echo "Also: ${aliases// /, }"
  if takes_name "$1"; then
    echo "-n NAME picks the container; it can be left out when only one exists."
  fi
  if declare -F "$fn" >/dev/null; then echo; "$fn"; fi
}

# Splits the command line into NAME (from -n/--name), CMD and CMD_ARGS.
#   -n is accepted before the command and anywhere after it (until --), except for exec:
#   there it ends at the first argument that isn't an option, so `sand exec head -n 5 f`
#   passes -n 5 on to head.
# Returns 1 when the command asks for help (-h/--help among its options).
parse_command_line() {
  NAME="" CMD="" CMD_ARGS=()
  local cmd="" stop=0 help=0
  while [ $# -gt 0 ]; do
    if [ $stop = 0 ]; then
      case "$1" in
        -n|--name) [ $# -ge 2 ] || usage_error "$1 needs a container name"; NAME="$2"; shift 2; continue ;;
        --name=*) NAME="${1#*=}"; shift; continue ;;
        --) [ -n "$cmd" ] && stop=1 ;;
        -h|--help) if [ -n "$cmd" ]; then help=1; shift; continue; fi ;;
      esac
    fi
    if [ -z "$cmd" ]; then
      cmd="$1"; shift; continue
    fi
    # exec: options end at the command to run
    [ "$cmd" = exec ] && [ $stop = 0 ] && [[ "$1" != -* ]] && stop=1
    CMD_ARGS+=("$1"); shift
  done
  cmd="${cmd:-help}"
  CMD="$(canonical_cmd "$cmd")" || usage_error "Unknown command '$cmd' (see: sand help)"
  [ $help = 0 ]
}

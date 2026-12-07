# Minimal dependency-free terminal widgets (bash 4+). All I/O goes through /dev/tty.
#   ui_select  "Title" default_index opt...        -> sets UI_INDEX
#   ui_multi   "Title" "0 1 0 ..." opt...          -> sets UI_CHECKED (array of 0/1)
#   ui_select_all "Title" default "Tick label" opt... -> sets UI_INDEX, and UI_ALL (0/1): a box
#                                                     under the options, ticked with space
#   ui_input   "Prompt" default                    -> sets UI_VALUE
#   ui_confirm "Question" [y|n]                    -> exit status

_ui_c() { [ -n "${NO_COLOR:-}" ] || printf '\e[%sm' "$1"; }   # colour on the terminal, unless NO_COLOR
# Restore the cursor and echo only if a widget changed them: touching the terminal otherwise
# can stop a process that isn't in the foreground (SIGTTOU), e.g. `sand version` run in the background
UI_TTY_TOUCHED=0
_ui_cursor_on() {
  [ "$UI_TTY_TOUCHED" = 1 ] || return 0
  { printf '\e[?25h' >/dev/tty; stty echo </dev/tty; } 2>/dev/null || true
}
trap _ui_cursor_on EXIT

_ui_menu() { # mode title opts...
  local mode="$1" title="$2"; shift 2
  local -a opts=("$@"); local n=${#opts[@]} i key rest cur=${UI_INDEX:-0} drawn=0
  local hint="↑/↓ move · enter select"
  [ "$mode" = multi ] && hint="↑/↓ move · space toggle · a all/none · enter confirm"
  local lines=$n; [ "$mode" = all ] && { hint="↑/↓ move · space tick the box · enter select"; lines=$((n + 1)); }
  printf '\n%s%s%s  %s(%s)%s\n' "$(_ui_c '1;36')" "$title" "$(_ui_c 0)" "$(_ui_c 2)" "$hint" "$(_ui_c 0)" >/dev/tty
  UI_TTY_TOUCHED=1; printf '\e[?25l' >/dev/tty
  while true; do
    [ $drawn -eq 1 ] && printf '\e[%dA' "$lines" >/dev/tty
    drawn=1
    for ((i = 0; i < n; i++)); do
      local ptr="  " box=""
      [ $i -eq $cur ] && ptr="$(_ui_c '1;36')❯$(_ui_c 0) "
      if [ "$mode" = multi ]; then
        if [ "${UI_CHECKED[i]:-0}" = 1 ]; then box="$(_ui_c 32)[x]$(_ui_c 0) "; else box="[ ] "; fi
      fi
      if [ $i -eq $cur ]; then printf '\e[2K%s%s%s%s%s\n' "$ptr" "$box" "$(_ui_c 1)" "${opts[i]}" "$(_ui_c 0)" >/dev/tty
      else printf '\e[2K%s%s%s\n' "$ptr" "$box" "${opts[i]}" >/dev/tty; fi
    done
    if [ "$mode" = all ]; then
      if [ "$UI_ALL" = 1 ]; then box="$(_ui_c 32)[x]$(_ui_c 0)"; else box="[ ]"; fi
      printf '\e[2K  %s %s\n' "$box" "$UI_ALL_LABEL" >/dev/tty
    fi
    IFS= read -rsn1 key </dev/tty
    if [ "$key" = $'\e' ]; then
      IFS= read -rsn2 -t 0.05 rest </dev/tty || true; key="$key$rest"
    fi
    case "$key" in
      $'\e[A'|k) cur=$(((cur - 1 + n) % n)) ;;
      $'\e[B'|j) cur=$(((cur + 1) % n)) ;;
      ' ') if [ "$mode" = multi ]; then UI_CHECKED[cur]=$((1 - ${UI_CHECKED[cur]:-0}))
           elif [ "$mode" = all ]; then UI_ALL=$((1 - UI_ALL)); fi ;;
      a) if [ "$mode" = multi ]; then
           local any=0; for ((i = 0; i < n; i++)); do [ "${UI_CHECKED[i]:-0}" = 1 ] && any=1; done
           for ((i = 0; i < n; i++)); do UI_CHECKED[i]=$((1 - any)); done
         fi ;;
      '') break ;;
      $'\x03'|q) _ui_cursor_on; echo >/dev/tty; exit 130 ;;
    esac
  done
  printf '\e[?25h' >/dev/tty
  UI_INDEX=$cur
}

ui_select() { local title="$1"; UI_INDEX="$2"; shift 2; _ui_menu single "$title" "$@"; }

ui_select_all() {
  local title="$1"; UI_INDEX="$2"; UI_ALL_LABEL="$3"; UI_ALL=0; shift 3
  _ui_menu all "$title" "$@"
}

ui_multi() {
  local title="$1" pre="$2"; shift 2
  read -r -a UI_CHECKED <<<"$pre"; UI_INDEX=0
  _ui_menu multi "$title" "$@"
}

ui_input() {
  printf '\n' >/dev/tty
  IFS= read -r -e -i "$2" -p "$(_ui_c '1;36')$1$(_ui_c 0): " UI_VALUE </dev/tty
}

ui_confirm() {
  local def="${2:-y}" ans hint="[Y/n]"; [ "$def" = n ] && hint="[y/N]"
  IFS= read -r -p "$(_ui_c 1)$1$(_ui_c 0) $hint " ans </dev/tty
  ans="${ans:-$def}"; [[ "$ans" =~ ^[Yy] ]]
}

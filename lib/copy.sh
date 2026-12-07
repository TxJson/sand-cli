# Copying in and out of a container: sand cp-in and cp-out.
# shellcheck shell=bash
# shellcheck disable=SC2088   # a literal ~ here is the container's home, matched or shown as text
#
# The files first go to a staging folder on the receiving side (in the container for cp-in, next
# to the destination on the host for cp-out). lib/sh/copy-merge.sh lists what the destination
# already has, sand asks what to do about each (or follows --overwrite, --rename or --skip), and
# the same script then moves the files into place. The destination is untouched until every
# answer is in, so a refusal or Ctrl-C changes nothing.

CTR_HOME=/home/dev
COPY_STAGE_CTR=""   # the container's staging folder while cp-in runs; cleanup removes it

ctr_path() { # path as typed -> absolute path in the container. ~ is the container's home, also
  # when the host's shell already turned it into the host's home (sand cp-in x ~/work)
  local p="$1"
  while [ "${#p}" -gt 1 ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  if [ -n "${HOME:-}" ] && [ "$HOME" != / ]; then
    case "$p" in "$HOME") p="~" ;; "$HOME"/*) p="~/${p#"$HOME"/}" ;; esac
  fi
  case "$p" in
    "~") echo "$CTR_HOME" ;;
    "~/"*) echo "$CTR_HOME/${p#\~/}" ;;
    /*) echo "$p" ;;
    *) echo "$CTR_HOME/$p" ;;
  esac
}

ctr_shown() { case "$1" in "$CTR_HOME") echo "~" ;; "$CTR_HOME"/*) echo "~/${1#"$CTR_HOME"/}" ;; *) echo "$1" ;; esac; }

merge_host() { sh "$ROOT/lib/sh/copy-merge.sh" "$@"; }
merge_ctr()  { dexec sh -c "$(cat "$ROOT/lib/sh/copy-merge.sh")" copy-merge "$@"; }

copy_policy() { # option -> o, r or s in COPY_POLICY; fails for anything else
  case "$1" in
    --overwrite) COPY_POLICY=o ;;
    --rename|--keep-both) COPY_POLICY=r ;;
    --skip) COPY_POLICY=s ;;
    *) return 1 ;;
  esac
}

copy_args() { # args... -> ARGS (positional) and COPY_POLICY (ask unless an option says)
  COPY_POLICY=ask
  local -a rest=(); local seen=""
  while [ $# -gt 0 ]; do
    if copy_policy "$1"; then
      [ -z "$seen" ] || [ "$seen" = "$1" ] || usage_error "Pick one of --overwrite, --rename and --skip"
      seen="$1"
    else rest+=("$1"); fi
    shift
  done
  positional 1 2 ${rest[@]+"${rest[@]}"}
}

# Asks about each path the destination already has, then moves the staged files in.
copy_merge() { # runner stage target shown-target
  local run="$1" stage="$2" target="$3" shown="$4" scan line k rel p a
  scan="$("$run" scan "$stage" "$target")"
  local files=s folders=m clashes=s   # for whatever isn't answered one by one
  [ "$COPY_POLICY" = ask ] || { files="$COPY_POLICY" clashes="$COPY_POLICY"; }
  local all_f="" all_d="" all_x=""    # answers ticked "for all"
  local -a acts=() undecided=(); local -A gone=()   # gone: folders not merged; nothing inside is asked about
  while IFS= read -r line <&3; do   # fd 3: stdin stays the terminal, for is_tty and the questions
    [ -n "$line" ] || continue
    k="${line%% *}" rel="${line#* }"
    [ "$k" != I ] || continue
    p="$rel"; while [[ "$p" == */* ]]; do p="${p%/*}"; [ -z "${gone[$p]:-}" ] || continue 2; done
    a=""
    case "$k" in
      D) if [ "$COPY_POLICY" != ask ]; then a=m; else a="$all_d"; fi ;;
      F) if [ "$COPY_POLICY" != ask ]; then a="$COPY_POLICY"; else a="$all_f"; fi ;;
      X) if [ "$COPY_POLICY" != ask ]; then a="$COPY_POLICY"; else a="$all_x"; fi ;;
    esac
    if [ -z "$a" ]; then
      if ! is_tty; then
        if [ "$k" = D ]; then a=m; else undecided+=("$shown/$rel"); continue; fi
      else
        copy_ask "$k" "$shown/$rel"; a="$COPY_ANSWER"
        if [ "$UI_ALL" = 1 ]; then
          case "$k" in D) all_d="$a" folders="$a" ;; F) all_f="$a" files="$a" ;; X) all_x="$a" clashes="$a" ;; esac
        else acts+=("$a" "$rel"); fi
      fi
    fi
    [ "$k" != D ] || [ "$a" = m ] || gone[$rel]=1
    [ "$k" != X ] || gone[$rel]=1
  done 3<<<"$scan"
  if [ ${#undecided[@]} -gt 0 ]; then
    local list; list="$(printf '  %s\n' "${undecided[@]:0:10}")"
    [ ${#undecided[@]} -le 10 ] || list+=$'\n'"  ... and $(( ${#undecided[@]} - 10 )) more"
    die "Nothing was copied: these already exist in the destination:"$'\n'"$list"$'\n'"Without a terminal to ask, pass --overwrite, --rename (keep both as name-1) or --skip"
  fi
  local out; out="$("$run" apply "$stage" "$target" "$files" "$folders" "$clashes" ${acts[@]+"${acts[@]}"})"
  copy_report "$out" "$shown"
}

copy_ask() { # kind shown-path -> COPY_ANSWER (o, r, s or m), UI_ALL
  local -a codes
  case "$1" in
    F) ui_select_all "$2 already exists, with different content" 1 "Do this for all files that exist" \
         "Overwrite it" "Keep both: copy the new one as name-1, name-2..." "Skip it, keep what is there"
       codes=(o r s) ;;
    D) ui_select_all "Folder $2 already exists" 0 "Do this for all folders that exist" \
         "Merge: copy into it, asking about files that exist" "Keep both: copy the new one as name-1, name-2..." "Skip it, keep what is there"
       codes=(m r s) ;;
    X) ui_select_all "$2 already exists, and one of them is a folder, the other a file" 1 "Do this for all of these" \
         "Replace it (deletes what is there)" "Keep both: copy the new one as name-1, name-2..." "Skip it, keep what is there"
       codes=(o r s) ;;
  esac
  COPY_ANSWER="${codes[$UI_INDEX]}"
}

copy_report() { # apply output, shown target
  local line n_new=0 n_over=0 n_ren=0 n_skip=0 n_same=0 old new
  local -a renames=()
  while IFS= read -r line; do
    case "$line" in
      R) IFS= read -r old; IFS= read -r new; renames+=("  $2/$old → $(basename "$new")") ;;
      "N "*) read -r _ n_new n_over n_ren n_skip n_same <<<"$line" ;;
    esac
  done <<<"$1"
  local -a parts=()
  [ "$n_new" = 0 ] || parts+=("$n_new new")
  [ "$n_over" = 0 ] || parts+=("$n_over overwritten")
  [ "$n_ren" = 0 ] || parts+=("$n_ren kept both")
  [ "$n_skip" = 0 ] || parts+=("$n_skip skipped")
  [ "$n_same" = 0 ] || parts+=("$n_same already there, identical")
  if [ ${#parts[@]} -gt 0 ]; then
    local joined; joined="$(printf '%s, ' "${parts[@]}")"; info "Files: ${joined%, }"
  fi
  [ ${#renames[@]} = 0 ] || printf '%s\n' "Copied under new names:" "${renames[@]}" >&2
}

cp_in() { # src dest(container path as typed)
  local src="${1/#\~/$HOME}" target real base
  [ -e "$src" ] || [ -L "$src" ] || die "No such file or folder: $src"
  real="$(realpath_f "$src")"; base="$(basename "$real")"
  target="$(ctr_path "${2:-work}")"
  dexec mkdir -p "$target" "$CTR_HOME/.cache"
  COPY_STAGE_CTR="$(dexec mktemp -d "$CTR_HOME/.cache/sand-cp.XXXXXX")"
  [ -n "$COPY_STAGE_CTR" ] || die "Could not make a staging folder in the container"
  docker cp "$real" "$(cname):$COPY_STAGE_CTR/" >/dev/null
  docker exec -u root "$(cname)" chown -R dev:dev "$COPY_STAGE_CTR"
  copy_merge merge_ctr "$COPY_STAGE_CTR" "$target" "$(ctr_shown "$target")"
  dexec rm -rf "$COPY_STAGE_CTR"; COPY_STAGE_CTR=""
  ok "Copied $src → $(ctr_shown "$target")/$base"
}

cmd_cp_in() {
  copy_args "$@"
  local src="${ARGS[0]/#\~/$HOME}"
  [ -e "$src" ] || [ -L "$src" ] || die "No such file or folder: $src"   # before starting anything
  resolve_name; ensure_running; cp_in "$src" "${ARGS[1]:-work}"
}

cmd_cp_out() {
  copy_args "$@"
  resolve_name; ensure_running
  local src dest="${ARGS[1]:-.}" target name stage
  src="$(ctr_path "${ARGS[0]}")"; dest="${dest/#\~/$HOME}"
  [ "$src" != / ] || usage_error "Copy a folder or file, not the container's whole filesystem"
  dexec test -e "$src" || dexec test -L "$src" || die "No such file or folder in the container: $(ctr_shown "$src")"
  if [ -d "$dest" ]; then target="$dest" name="$(basename "$src")"
  elif [[ "$dest" == */ ]]; then mkdir -p "$dest"; target="$dest" name="$(basename "$src")"
  else
    target="$(dirname "$dest")" name="$(basename "$dest")"
    [ -d "$target" ] || die "No such folder: $target"
  fi
  target="${target%/}"; [ -n "$target" ] || target=/
  stage="$(mktemp -d "$target/.sand-cp.XXXXXX")" || die "Can't write to $target"
  TMP_DIRS+=("$stage")
  docker cp "$(cname):$src" "$stage/$name" >/dev/null
  copy_merge merge_host "$stage" "$target" "$target"
  rm -rf "$stage"
  ok "Copied $(ctr_shown "$src") → $target/$name"
}

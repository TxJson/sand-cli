#!/bin/sh
# Moves a staged copy into its destination, for sand cp-in and cp-out. Runs on whichever side
# receives the files: the host (cp-out) or the container (cp-in), so plain POSIX sh that
# busybox runs too.
#
#   copy-merge.sh scan STAGE TARGET
#     One line per path in STAGE that already exists in TARGET, parents before their contents:
#       D rel   a folder on both sides             I rel   the same file, same content
#       F rel   a file on both sides, different    X rel   a file on one side, a folder on the other
#
#   copy-merge.sh apply STAGE TARGET FILES FOLDERS CLASHES [ACTION REL]...
#     Moves everything in STAGE into TARGET. A path TARGET doesn't have is moved in. One it has
#     gets its own ACTION if given, otherwise FILES (F), FOLDERS (D) or CLASHES (X):
#       o  overwrite: replace what is there      r  keep both: the new one gets -1, -2, ...
#       s  skip: leave what is there             m  merge (folders): go inside
#     Identical files are always left alone. Prints "R" and the old and new path, one per line,
#     for each renamed path, then "N new overwritten renamed skipped identical".
set -eu
mode="$1" stage="$2" target="$3"
shift 3
NL='
'

exists() { [ -e "$1" ] || [ -L "$1" ]; }
is_dir() { [ -d "$1" ] && [ ! -L "$1" ]; }
same_content() { # file file: cmp where there is one (diffutils isn't in every image), else sha256
  if command -v cmp >/dev/null 2>&1; then cmp -s "$1" "$2"
  else [ "$(sha256sum <"$1")" = "$(sha256sum <"$2")" ]; fi
}

kind() { # rel (on both sides) -> D, I, F or X
  s="$stage/$1" t="$target/$1"
  if is_dir "$s" && is_dir "$t"; then echo D
  elif is_dir "$s" || is_dir "$t"; then echo X
  elif [ -L "$s" ] && [ -L "$t" ] && [ "$(readlink "$s")" = "$(readlink "$t")" ]; then echo I
  elif [ ! -L "$s" ] && [ ! -L "$t" ] && same_content "$s" "$t"; then echo I
  else echo F; fi
}

paths() { # every path in STAGE, relative, parents first
  (cd "$stage" && find .) | while IFS= read -r p; do
    if [ "$p" != . ]; then printf '%s\n' "${p#./}"; fi
  done
}

if [ "$mode" = scan ]; then
  paths | while IFS= read -r rel; do
    if exists "$target/$rel"; then printf '%s %s\n' "$(kind "$rel")" "$rel"; fi
  done
  exit 0
fi

[ "$mode" = apply ] || { echo "copy-merge.sh: unknown mode $mode" >&2; exit 2; }
files="$1" folders="$2" clashes="$3"
shift 3
acts="$NL"
while [ $# -ge 2 ]; do acts="$acts$1 $2$NL"; shift 2; done

action() { # rel kind -> o, r, s or m
  case "$acts" in
    *"${NL}o $1$NL"*) echo o ;;
    *"${NL}r $1$NL"*) echo r ;;
    *"${NL}s $1$NL"*) echo s ;;
    *"${NL}m $1$NL"*) echo m ;;
    *) case "$2" in D) echo "$folders" ;; X) echo "$clashes" ;; *) echo "$files" ;; esac ;;
  esac
}

free_name() { # rel -> the same path with -1, -2... before the extension (a folder: at the end),
  # free in TARGET and in STAGE, so a later file can't land on it
  case "$1" in */*) dir="${1%/*}/" ;; *) dir="" ;; esac
  base="${1##*/}" stem="${1##*/}" ext=""
  if ! is_dir "$stage/$1"; then
    first="${base%"${base#?}"}" rest="${base#?}"   # a leading dot belongs to the name: .bashrc-1
    case "$rest" in *.*) stem="$first${rest%%.*}" ext=".${rest#*.}" ;; esac
  fi
  n=1
  while exists "$target/$dir$stem-$n$ext" || exists "$stage/$dir$stem-$n$ext"; do n=$((n + 1)); done
  printf '%s\n' "$dir$stem-$n$ext"
}

count() { # path -> how many files it holds (a file: 1)
  if is_dir "$1"; then find "$1" ! -type d | wc -l | tr -d ' '; else echo 1; fi
}

new=0 over=0 ren=0 skip=0 same=0
list="$(paths)"
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  s="$stage/$rel" t="$target/$rel"
  exists "$s" || continue   # it moved in, or was skipped, with the folder it was in
  if ! exists "$t"; then
    new=$((new + $(count "$s"))); mv "$s" "$t"; continue
  fi
  k="$(kind "$rel")"
  if [ "$k" = I ]; then same=$((same + 1)); continue; fi
  a="$(action "$rel" "$k")"
  if [ "$k" = D ] && [ "$a" != r ] && [ "$a" != s ]; then continue; fi   # merge: its contents come next
  case "$a" in
    o) over=$((over + $(count "$s"))); rm -rf "$t"; mv "$s" "$t" ;;
    r) n="$(free_name "$rel")"; mv "$s" "$target/$n"; ren=$((ren + 1)); printf 'R\n%s\n%s\n' "$rel" "$n" ;;
    *) skip=$((skip + $(count "$s"))); rm -rf "$s" ;;
  esac
done <<EOF
$list
EOF
echo "N $new $over $ren $skip $same"

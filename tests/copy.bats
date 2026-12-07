#!/usr/bin/env bats
# cp-in and cp-out: container paths, and what happens to files the destination already has.
# The fake docker keeps the container's filesystem in $CTR (FAKE_DOCKER_ROOT).
load helpers
setup() {
  common_setup
  export CTR="$BATS_TEST_TMPDIR/ctr" FAKE_DOCKER_RUNNING=1
  export FAKE_DOCKER_ROOT="$CTR"
  mkdir -p "$CTR/home/dev/work" "$CTR/run/sand"; touch "$CTR/run/sand/net"
  make_instance alpha
  SRC="$BATS_TEST_TMPDIR/src"; mkdir -p "$SRC/proj/sub"
  echo new >"$SRC/proj/a.txt"; echo same >"$SRC/proj/same.txt"; echo b >"$SRC/proj/sub/b.tar.gz"
}
sand() { "$REPO_ROOT/bin/sand" "$@" -n alpha </dev/null; }
existing() { # the container already has proj/ with an older a.txt and the same same.txt
  mkdir -p "$CTR/home/dev/work/proj/sub"
  echo old >"$CTR/home/dev/work/proj/a.txt"; echo same >"$CTR/home/dev/work/proj/same.txt"
  echo old-b >"$CTR/home/dev/work/proj/sub/b.tar.gz"
}
merge() { sh "$REPO_ROOT/lib/sh/copy-merge.sh" "$@"; }

@test "container paths: ~ is the container's home, also after the host shell expanded it" {
  export HOME=/home/snowfox   # a host home that isn't the container's
  run sand_eval 'for p in work "~" "~/work/x" "$HOME" "$HOME/work" "$HOME/work/" /tmp/x /home/dev/y; do ctr_path "$p"; done'
  [ "$output" = "$(printf '%s\n' /home/dev/work /home/dev /home/dev/work/x /home/dev /home/dev/work /home/dev/work /tmp/x /home/dev/y)" ]
  run sand_eval 'HOME=/; ctr_path /x'
  [ "$output" = /x ]
}

@test "cp-in DEST given as ~/work lands in the container's ~/work, not under the host's home path" {
  export HOME=/home/snowfox
  run sand cp-in "$SRC/proj" /home/snowfox/work   # what the shell makes of ~/work
  [ "$status" -eq 0 ]; [[ "$output" == *"→ ~/work/proj"* ]]
  [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = new ]
  [ ! -e "$CTR/home/dev/home" ]
  run sand cp-in "$SRC/proj/a.txt" '~/notes'   # quoted: sand expands it
  [ "$status" -eq 0 ]; [ -f "$CTR/home/dev/notes/a.txt" ]
}

@test "the merge script finds what exists, and its kind" {
  existing; mkdir -p "$SRC/proj/clash" "$CTR/home/dev/work/proj"; touch "$CTR/home/dev/work/proj/clash"
  run merge scan "$SRC" "$CTR/home/dev/work"
  [ "$status" -eq 0 ]
  [ "$(sort <<<"$output")" = "$(printf '%s\n' 'D proj' 'D proj/sub' 'F proj/a.txt' 'F proj/sub/b.tar.gz' 'I proj/same.txt' 'X proj/clash')" ]
}

@test "the merge script: overwrite, keep both with -1 before the extension, skip, merge" {
  existing; touch "$CTR/home/dev/work/proj/sub/b-1.tar.gz"
  echo rc >"$SRC/proj/.bashrc"; echo rc-old >"$CTR/home/dev/work/proj/.bashrc"
  run merge apply "$SRC" "$CTR/home/dev/work" s m s o proj/a.txt r proj/sub/b.tar.gz r proj/.bashrc
  [ "$status" -eq 0 ]
  W="$CTR/home/dev/work/proj"
  [ "$(cat "$W/a.txt")" = new ]                                      # overwritten
  [ "$(cat "$W/sub/b.tar.gz")" = old-b ]; [ "$(cat "$W/sub/b-2.tar.gz")" = b ]   # -1 was taken
  [ "$(cat "$W/.bashrc")" = rc-old ]; [ "$(cat "$W/.bashrc-1")" = rc ]
  [ "${lines[-1]}" = "N 0 1 2 0 1" ]
}

@test "the merge script: a folder kept both or skipped takes its whole content with it" {
  existing
  run merge apply "$SRC" "$CTR/home/dev/work" o r s
  [ "$status" -eq 0 ]
  [ -d "$CTR/home/dev/work/proj-1/sub" ]; [ "$(cat "$CTR/home/dev/work/proj-1/a.txt")" = new ]
  [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = old ]
  existing; mkdir -p "$SRC/proj"; echo new >"$SRC/proj/a.txt"
  run merge apply "$SRC" "$CTR/home/dev/work" o s s
  [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = old ]; [ "${lines[-1]}" = "N 0 0 0 1 0" ]
}

@test "without a terminal, cp-in copies nothing over existing files unless told how" {
  existing
  run sand cp-in "$SRC/proj"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Nothing was copied"* ]]; [[ "$output" == *"~/work/proj/a.txt"* ]]; [[ "$output" == *"--overwrite"* ]]
  [[ "$output" != *"same.txt"* ]]   # identical files need no answer
  [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = old ]; [ ! -e "$CTR/home/dev/work/proj/sub/b-1.tar.gz" ]
  [ -z "$(ls -A "$CTR/home/dev/.cache")" ]   # the staging folder is gone
}

@test "cp-in --overwrite, --rename and --skip" {
  existing
  run sand cp-in "$SRC/proj" --skip
  [ "$status" -eq 0 ]; [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = old ]
  [[ "$output" == *"2 skipped, 1 already there, identical"* ]]
  run sand cp-in "$SRC/proj" --rename
  [ "$status" -eq 0 ]; [ "$(cat "$CTR/home/dev/work/proj/a-1.txt")" = new ]; [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = old ]
  [[ "$output" == *"~/work/proj/a.txt → a-1.txt"* ]]
  run sand cp-in "$SRC/proj" --overwrite
  [ "$status" -eq 0 ]; [ "$(cat "$CTR/home/dev/work/proj/a.txt")" = new ]; [ "$(cat "$CTR/home/dev/work/proj/sub/b.tar.gz")" = b ]
  [ -z "$(ls -A "$CTR/home/dev/.cache")" ]
}

@test "cp-in and cp-out take one way of handling existing files" {
  run sand cp-in "$SRC/proj" --skip --overwrite
  [ "$status" -eq 2 ]; [[ "$output" == *"Pick one of"* ]]
  run sand cp-out work --force
  [ "$status" -eq 2 ]
}

@test "cp-out copies into a folder or as a new name, and asks before replacing" {
  mkdir -p "$CTR/home/dev/work/proj"; echo inside >"$CTR/home/dev/work/proj/a.txt"
  OUT="$BATS_TEST_TMPDIR/out"; mkdir -p "$OUT"
  run sand cp-out "$HOME/work/proj" "$OUT"
  [ "$status" -eq 0 ]; [ "$(cat "$OUT/proj/a.txt")" = inside ]
  run sand cp-out work/proj/a.txt "$OUT/renamed.txt"
  [ "$status" -eq 0 ]; [ "$(cat "$OUT/renamed.txt")" = inside ]
  echo changed >"$CTR/home/dev/work/proj/a.txt"
  run sand cp-out work/proj "$OUT"
  [ "$status" -eq 1 ]; [[ "$output" == *"$OUT/proj/a.txt"* ]]; [ "$(cat "$OUT/proj/a.txt")" = inside ]
  run sand cp-out work/proj "$OUT" --rename
  [ "$status" -eq 0 ]; [ "$(cat "$OUT/proj/a-1.txt")" = changed ]
  [ -z "$(find "$OUT" -name '.sand-cp.*')" ]
  run sand cp-out work/missing "$OUT"
  [ "$status" -eq 1 ]; [[ "$output" == *"No such file or folder in the container"* ]]
}

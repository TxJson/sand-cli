#!/usr/bin/env bats
# Pure functions: images, families, ports, settings, VPN input checks, distro list.
load helpers
setup() { common_setup; }

@test "family detection covers derivatives and unknown distros" {
  run sand_eval 'printf "ID=linuxmint\nID_LIKE=\"ubuntu debian\"\n" | family_from_os_release'; [ "$output" = apt ]
  run sand_eval 'printf "ID=\"almalinux\"\nID_LIKE=\"rhel centos fedora\"\n" | family_from_os_release'; [ "$output" = dnf ]
  run sand_eval 'printf "ID=fedora\n" | family_from_os_release'; [ "$output" = dnf ]
  run sand_eval 'printf "ID=manjaro\nID_LIKE=arch\n" | family_from_os_release'; [ "$output" = pacman ]
  run sand_eval 'printf "ID=alpine\n" | family_from_os_release'; [ "$output" = apk ]
  run sand_eval 'printf "ID=nixos\n" | family_from_os_release'; [ "$output" = byo ]
  run sand_eval 'printf "" | family_from_os_release'; [ "$output" = byo ]
}

@test "your own family file for a distro wins" {
  mkdir -p "$SAND_CONFIG_DIR/families"; : >"$SAND_CONFIG_DIR/families/opensuse-tumbleweed.sh"
  run sand_eval 'printf "ID=\"opensuse-tumbleweed\"\nID_LIKE=\"opensuse suse\"\n" | family_from_os_release'
  [ "$output" = opensuse-tumbleweed ]
}

@test "image names split into repository and tag, and slug safely" {
  run sand_eval 'image_repo fedora:44; image_tag fedora:44; image_tag ubuntu'
  [ "${lines[0]}" = fedora ]; [ "${lines[1]}" = 44 ]; [ "${lines[2]}" = latest ]
  run sand_eval 'image_repo localhost:5000/team/dev:3; image_tag localhost:5000/team/dev:3'
  [ "${lines[0]}" = localhost:5000/team/dev ]; [ "${lines[1]}" = 3 ]
  run sand_eval 'image_slug ghcr.io/Me/Dev:1.2'; [ "$output" = ghcr.io-me-dev-1.2 ]
  run sand_eval 'BASE_IMAGE=fedora:44 IMAGE=""; iname'; [ "$output" = sand:fedora-44 ]
}

@test "every distro in distros.conf is complete and has a built-in family" {
  while IFS='|' read -r id label repo vers fam; do
    [ -n "$id" ] && [ -n "$label" ] && [ -n "$repo" ] && [ -n "$vers" ] && [ -n "$fam" ]
    [ -f "$REPO_ROOT/image/build/families/$fam.sh" ] || { echo "no family file for $id: $fam"; false; }
  done < <(sand_eval distro_rows)
  run sand_eval 'distro_field rocky 3'; [ "$output" = rockylinux/rockylinux ]
  run sand_eval 'distro_for_repo archlinux'; [ "$output" = arch ]
}

@test "port lists are validated, offset and expanded" {
  run sand_eval 'valid_ports "3000 5173 3100-3110:3000-3010"'; [ "$status" -eq 0 ]
  run sand_eval 'valid_ports "30a0"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "3000:"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "70000"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "0"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "3010-3000"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "3100-3110:3000-3005"'; [ "$status" -ne 0 ]
  run sand_eval 'valid_ports "08080:8080"'; [ "$status" -eq 0 ]
  run sand_eval 'offset_ports "3000-3002 8080" 100'; [ "$output" = "3100-3102:3000-3002 8180:8080" ]
  run sand_eval 'host_ports_of "3100-3102:3000-3002" | paste -sd, -'; [ "$output" = 3100,3101,3102 ]
}

@test "suggested ports avoid ports in use elsewhere" {
  make_instance other 'PORTS="3000-3010 4000 5000 5173 8000 8080 8888"'
  run sand_eval 'NAME=new; listening_ports() { :; }; suggest_ports'
  [ "$output" = "3100-3110:3000-3010 4100:4000 5100:5000 5273:5173 8100:8000 8180:8080 8988:8888" ]
}

@test "settings survive quotes, dollars and backticks" {
  run sand_eval 'NAME=t; load_cfg; VPN_COUNTRIES="a \"b\" \$HOME \`x\` \\n"; save_cfg; VPN_COUNTRIES=; load_cfg; printf "%s" "$VPN_COUNTRIES"'
  [ "$output" = 'a "b" $HOME `x` \n' ]
  run sand_eval 'NAME=t; load_cfg; AGENTS="a;b"; save_cfg'
  [ "$status" -ne 0 ]; [[ "$output" == *"Not saving"*AGENTS* ]]
}

@test "WireGuard keys and addresses are checked and cleaned" {
  run sand_eval "valid_wg_key '$(head -c32 /dev/urandom | base64)'"; [ "$status" -eq 0 ]
  run sand_eval 'valid_wg_key not-a-key'; [ "$status" -ne 0 ]
  run sand_eval 'clean_addresses "10.2.0.2/32, 2a07:b944::2:2/128"'; [ "$output" = "10.2.0.2/32,2a07:b944::2:2/128" ]
}

@test "gateway arguments never contain secret values" {
  make_instance alpha 'VPN="protonvpn"' 'WG_ADDRESSES="10.2.0.2/32"'
  run sand_eval 'NAME=alpha; load_cfg; gw_args'
  [ "$status" -eq 0 ]
  [[ "$output" == *"/run/secrets:ro"* ]]
  [[ "$output" == *"WIREGUARD_ADDRESSES=10.2.0.2/32"* ]]
  [[ "$output" != *PRIVATE_KEY* ]] && [[ "$output" != *PASSWORD* ]]
}

@test "editors: table lookups, SAND_EDITOR wins, unknown editor is refused" {
  run sand_eval 'editor_field code 2; editor_field codium 3; editor_ids | paste -sd" " -'
  [ "${lines[0]}" = "VS Code" ]; [ "${lines[1]}" = "jeanp413.open-remote-ssh" ]; [ "${lines[2]}" = "codium code cursor zed" ]
  SAND_EDITOR=zed run sand_eval 'default_editor'
  [ "$output" = zed ]
  make_instance box 'SSH_ACCESS="yes"' 'SSH_PORT="2299"'
  run "$REPO_ROOT/bin/sand" code -n box --editor vim
  [ "$status" -ne 0 ]; [[ "$output" == *"Unknown editor 'vim'"* ]]
}

@test "sand code refuses when SSH access is off" {
  make_instance box
  run "$REPO_ROOT/bin/sand" code -n box
  [ "$status" -ne 0 ]; [[ "$output" == *"SSH access is off"* ]]
}

@test "ssh config block is added once and removed cleanly, under WSL in both places" {
  export HOME="$BATS_TEST_TMPDIR/h"; mkdir -p "$HOME/.ssh"; printf 'Host other\n  User x\n' >"$HOME/.ssh/config"
  run sand_eval 'NAME=box SSH_PORT=2299; for d in $(ssh_client_dirs); do strip_ssh_block "$d/config"; { ssh_block; echo; cat "$d/config"; } >"$d/config.n"; mv "$d/config.n" "$d/config"; done; ssh_client_remove; cat "$HOME/.ssh/config"'
  [ "$output" = "$(printf 'Host other\n  User x')" ]
}

@test "the CPU limit is capped at what Docker has" {
  FAKE_NCPU=2 run sand_eval 'CPUS=4; effective_cpus; CPUS=1.5; effective_cpus; CPUS=""; effective_cpus; echo end'
  [ "$output" = "$(printf '2\n1.5\nend')" ]
  run sand_eval 'CPUS=4; effective_cpus'   # Docker doesn't say: keep the setting
  [ "$output" = 4 ]
}

@test "self-update treats a git worktree as a git checkout" {
  run sand_eval "ROOT='$BATS_TEST_TMPDIR'; echo 'gitdir: /elsewhere' >'$BATS_TEST_TMPDIR/.git'; install_method"
  [ "$output" = git ]
}

@test "image builds use pinned tools and Docker's own network unless asked" {
  for t in mise zellij gum starship gh; do
    for a in x86_64 aarch64; do
      grep -Eq "^$t\|$a\|https://github.com/[^|]+\|[0-9a-f]{64}$" "$REPO_ROOT/image/build/tools.lock" || { echo "no pin: $t $a"; false; }
    done
  done
  ! grep -Eq '\| *(ba)?sh' "$REPO_ROOT/image/build/tools.sh"
  run sand_eval 'BASE_IMAGE=fedora:44 FAMILY=dnf IMAGE=""; build_image'
  ! grep -q -- '--network host' "$FAKE_DOCKER_LOG"
  SAND_BUILD_HOST_NETWORK=1 run sand_eval 'BASE_IMAGE=fedora:44 FAMILY=dnf IMAGE=""; build_image'
  grep -q -- '--network host' "$FAKE_DOCKER_LOG"
  run sand_eval 'echo "$GLUETUN_IMAGE"'
  [[ "$output" == qmcgaw/gluetun:*@sha256:* ]]
}

# copy_profile against a fake container: a folder standing in for its /home/dev
fake_ctr_docker='docker() {
  case "$*" in
    *"tar -C /home/dev -xf -"*) tar -C "$CTR" -xf - ;;
    *) return 0 ;;
  esac
}
ctr_file_sums() { (cd "$CTR" && find "$@" -type f -exec sha256sum {} +) | LC_ALL=C sort; }'

@test "profiles are deleted only after every file arrived intact" {
  export HOME="$BATS_TEST_TMPDIR/h" CTR="$BATS_TEST_TMPDIR/ctr"; mkdir -p "$HOME/.claude/sub" "$CTR"
  echo token >"$HOME/.claude/sub/creds"; echo '{}' >"$HOME/.claude.json"
  run sand_eval "$fake_ctr_docker"'; NAME=x; copy_profile .claude .claude.json'
  [ "$status" -eq 0 ]; [ "$(cat "$CTR/.claude/sub/creds")" = token ]
  # the container ends up with a truncated file: verification fails
  run sand_eval "$fake_ctr_docker"'; ctr_file_sums() { : >"$CTR/.claude/sub/creds"; (cd "$CTR" && find "$@" -type f -exec sha256sum {} +) | LC_ALL=C sort; }; NAME=x; copy_profile .claude'
  [ "$status" -ne 0 ]; [[ "$output" == *"1 file(s) differ"* ]]
  # a file on this machine can't be read: the copy fails
  [ "$(id -u)" = 0 ] || { chmod 000 "$HOME/.claude/sub/creds"
    run sand_eval "$fake_ctr_docker"'; NAME=x; copy_profile .claude'
    [ "$status" -ne 0 ]; [[ "$output" == *"failed"* ]]; }
}

@test "a second sand command on the same container waits for the first" {
  command -v flock >/dev/null || skip "no flock here"
  make_instance alpha
  mkdir -p "$SAND_CONFIG_DIR/locks"
  ( exec 9>"$SAND_CONFIG_DIR/locks/alpha.lock"; flock 9; sleep 2 ) &
  sleep 0.5
  start=$(date +%s)
  run "$REPO_ROOT/bin/sand" down -n alpha
  [ "$status" -eq 0 ]; [[ "$output" == *"Waiting for another sand command"* ]]
  [ $(( $(date +%s) - start )) -ge 1 ]
  wait
  # a shell session doesn't keep the lock
  FAKE_DOCKER_RUNNING=1 run sand_eval 'NAME=alpha; ensure_running; [ -z "$LOCK_FD" ]'
  [ "$status" -eq 0 ]
}

@test "a read-only ssh config is left alone, with the block to add by hand" {
  [ "$(id -u)" != 0 ] || skip "root can write any file"
  export HOME="$BATS_TEST_TMPDIR/h"; mkdir -p "$HOME/.ssh"; printf 'Host other\n' >"$HOME/.ssh/config"; chmod 444 "$HOME/.ssh/config"
  run sand_eval 'NAME=box SSH_PORT=2299; docker() { echo "ssh-ed25519 AAAA"; }; ssh_client_setup'
  [ "$status" -eq 0 ]; [[ "$output" == *"can't be changed"*"Host sand-box"* ]]
  [ "$(cat "$HOME/.ssh/config")" = "Host other" ]; [ ! -e "$HOME/.ssh/config.sand-tmp" ]
}

@test "editor launchers with spaces in their path, and flatpak ones, start" {
  mkdir -p "$BATS_TEST_TMPDIR/my editor"
  printf '#!/bin/sh\necho "ran: $*"\n' >"$BATS_TEST_TMPDIR/my editor/code"; chmod +x "$BATS_TEST_TMPDIR/my editor/code"
  run sand_eval "editor_bin() { echo '$BATS_TEST_TMPDIR/my editor/code'; }; editor_run code --version"
  [ "$output" = "ran: --version" ]
  run sand_eval 'flatpak() { echo "flatpak: $*"; }; editor_bin() { echo "flatpak run com.visualstudio.code"; }; editor_run code a b'
  [ "$output" = "flatpak: run com.visualstudio.code a b" ]
}

@test "a package self-update without gpg stops before installing anything" {
  run sand_eval 'command() { [ "$2" = gpg ] && return 1; builtin command "$@"; }; curl() { : >"${@: -1}"; }; update_package rpm v9.9.9'
  [ "$status" -ne 0 ]; [[ "$output" == *"gpg is needed"* ]]
}

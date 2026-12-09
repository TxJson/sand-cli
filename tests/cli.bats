#!/usr/bin/env bats
# Command line: help, version, argument parsing, errors.
load helpers
setup() { common_setup; }

@test "help lists every command group" {
  run "$REPO_ROOT/bin/sand" help
  [ "$status" -eq 0 ]
  for g in Containers Use "Network & VPN" "Agents & tools" Backup Images "This tool"; do
    [[ "$output" == *"$g"* ]] || { echo "missing group: $g"; false; }
  done
}

@test "no arguments shows help" {
  run "$REPO_ROOT/bin/sand"
  [ "$status" -eq 0 ]; [[ "$output" == *"usage: sand"* ]]
}

@test "version prints the VERSION file" {
  run "$REPO_ROOT/bin/sand" version
  [ "$status" -eq 0 ]; [ "$output" = "sand $(cat "$REPO_ROOT/VERSION")" ]
}

@test "unknown command is a usage error" {
  run "$REPO_ROOT/bin/sand" frobnicate
  [ "$status" -eq 2 ]; [[ "$output" == *"Unknown command 'frobnicate'"* ]]
}

@test "every command in the table has a function, and every command function is in the table" {
  run sand_eval 'for c in $(command_names); do declare -F "cmd_${c//-/_}" >/dev/null || echo "no function: $c"; done
                 for f in $(declare -F | awk "\$3 ~ /^cmd_/ {print \$3}"); do
                   c="${f#cmd_}"; command_field "${c//_/-}" 1 >/dev/null || echo "not in the table: $f"; done'
  [ "$status" -eq 0 ]; [ -z "$output" ]
}

@test "every command answers --help without touching docker, and help COMMAND matches" {
  for c in $(sand_eval command_names); do
    : >"$FAKE_DOCKER_LOG"
    run "$REPO_ROOT/bin/sand" "$c" --help
    [ "$status" -eq 0 ] || { echo "$c --help: $output"; false; }
    [[ "${lines[0]}" == "usage: sand $c"* ]] || { echo "$c: ${lines[0]}"; false; }
    [ ! -s "$FAKE_DOCKER_LOG" ] || { echo "$c --help called docker"; cat "$FAKE_DOCKER_LOG"; false; }
    run "$REPO_ROOT/bin/sand" help "$c"
    [[ "${lines[0]}" == "usage: sand $c"* ]]
  done
  run "$REPO_ROOT/bin/sand" -n x rebuild -h
  [ "$status" -eq 0 ]; [ ! -s "$FAKE_DOCKER_LOG" ]
}

@test "commands refuse arguments and options they don't take" {
  make_instance alpha
  for args in "up extra" "down --force" "update --help-me" "shell foo" "rebuild --fresh" "rebuild x" \
              "cp-out a b c" "export a b" "export -y" "destroy --force" "wipe x" "build a b" \
              "self-update 1 2" "import" "cp-in" "version x" "list --all" "setup --nope" "code a b"; do
    : >"$FAKE_DOCKER_LOG"
    # shellcheck disable=SC2086
    run "$REPO_ROOT/bin/sand" $args -n alpha
    [ "$status" -eq 2 ] || { echo "sand $args: status $status: $output"; false; }
    [[ "$output" == *"usage: sand"* ]] || { echo "sand $args: $output"; false; }
    ! grep -qE "docker (create|start|build|rm|stop|run|exec)" "$FAKE_DOCKER_LOG" || { echo "sand $args acted"; false; }
  done
}

@test "exec passes its command's own -n and --help through" {
  run sand_eval 'cmd_exec() { echo "NAME=$NAME ARGS=$*"; }; main exec head -n 5 f'
  [ "$output" = "NAME= ARGS=head -n 5 f" ]
  run sand_eval 'cmd_exec() { echo "NAME=$NAME ARGS=$*"; }; main exec -n box ls --help'
  [ "$output" = "NAME=box ARGS=ls --help" ]
  run sand_eval 'cmd_exec() { echo "NAME=$NAME ARGS=$*"; }; main -n box exec -- ls -n z'
  [ "$output" = "NAME=box ARGS=-- ls -n z" ]
  run "$REPO_ROOT/bin/sand" exec
  [ "$status" -eq 2 ]; [[ "$output" == *"Missing the command"* ]]
}

@test "-n works before and after the command, --name= too, and stops at --" {
  run sand_eval 'cmd_exec() { echo "NAME=$NAME ARGS=$*"; }; main -n box exec -- ls -n z'
  [ "$output" = "NAME=box ARGS=-- ls -n z" ]
  run sand_eval 'cmd_up() { echo "NAME=$NAME"; }; main up --name=other'
  [ "$output" = "NAME=other" ]
  run sand_eval 'cmd_up() { echo "NAME=$NAME"; }; main up -n third'
  [ "$output" = "NAME=third" ]
}

@test "a NAME variable from the environment is ignored" {
  NAME=hostname-from-wsl run sand_eval 'cmd_up() { echo "NAME=[$NAME]"; }; main up'
  [ "$output" = "NAME=[]" ]
}

@test "invalid container names are rejected" {
  run "$REPO_ROOT/bin/sand" up -n "Bad Name"
  [ "$status" -eq 1 ]; [[ "$output" == *"Invalid name"* ]]
}

@test "commands on a missing container explain how to create it" {
  run "$REPO_ROOT/bin/sand" up -n ghost
  [ "$status" -eq 1 ]; [[ "$output" == *"sand setup -n ghost"* ]]
}

@test "with several containers and no terminal, -n is required" {
  make_instance a; make_instance b
  run "$REPO_ROOT/bin/sand" up </dev/null
  [ "$status" -eq 1 ]; [[ "$output" == *"pick one with -n"* ]]
}

@test "list shows containers, never secret files, and status absent on one line" {
  make_instance alpha 'NET="strict"'
  mkdir -p "$SAND_CONFIG_DIR/secrets"; echo x >"$SAND_CONFIG_DIR/secrets/alpha.env"
  run "$REPO_ROOT/bin/sand" list
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [[ "${lines[1]}" == alpha*ubuntu:26.04*strict*NONE*absent* ]]
}

@test "destroy and wipe refuse without a terminal unless --yes" {
  make_instance alpha
  run "$REPO_ROOT/bin/sand" destroy -n alpha </dev/null
  [ "$status" -eq 1 ]; [[ "$output" == *"--yes"* ]]
  run "$REPO_ROOT/bin/sand" destroy -n alpha --yes
  [ "$status" -eq 0 ]; [ ! -e "$SAND_CONFIG_DIR/instances/alpha.env" ]
}

@test "vpn-test explains when the container has no VPN" {
  make_instance alpha
  run "$REPO_ROOT/bin/sand" vpn-test -n alpha
  [ "$status" -eq 1 ]; [[ "$output" == *"has no VPN"* ]]
  run "$REPO_ROOT/bin/sand" vpn-ping -n alpha
  [[ "$output" == *"has no VPN"* ]]
}

@test "vpn-test explains when the gateway is not running" {
  make_instance alpha 'VPN="mullvad"' 'SECRET_STORE="plain"' 'SECRET_KEYS="WIREGUARD_PRIVATE_KEY"'
  run "$REPO_ROOT/bin/sand" vpn-test -n alpha
  [ "$status" -eq 1 ]; [[ "$output" == *"is not running"* ]]
}

@test "build of an image that doesn't exist fails clearly" {
  run "$REPO_ROOT/bin/sand" build no-such/image:1
  [ "$status" -eq 1 ]; [[ "$output" == *"Could not pull no-such/image:1"* ]]
}

@test "setup refuses to run interactively without a terminal" {
  run "$REPO_ROOT/bin/sand" setup </dev/null
  [ "$status" -eq 1 ]; [[ "$output" == *"--defaults"* ]]
}

@test "sand under sudo refuses and explains the docker group" {
  run sand_eval 'id() { echo 0; }; SUDO_USER=alice; main list'
  [ "$status" -eq 1 ]; [[ "$output" == *"without sudo"* ]]; [[ "$output" == *"usermod -aG docker alice"* ]]
  run sand_eval 'id() { echo 0; }; SUDO_USER=alice; main version'
  [ "$status" -eq 0 ]
  run sand_eval 'id() { echo 0; }; SUDO_USER=alice SAND_ALLOW_ROOT=1; main list'
  [ "$status" -eq 0 ]
}

@test "a Docker socket without permission explains the docker group" {
  [ "$(id -u)" != 0 ] || skip "root can write any file"
  touch "$BATS_TEST_TMPDIR/sock"; chmod 000 "$BATS_TEST_TMPDIR/sock"
  run sand_eval "DOCKER_SOCK='$BATS_TEST_TMPDIR/sock'; docker() { return 1; }; main list"
  [ "$status" -eq 1 ]; [[ "$output" == *"No permission to use Docker"* ]]; [[ "$output" == *"usermod -aG docker"* ]]
  run sand_eval "DOCKER_SOCK='$BATS_TEST_TMPDIR/sock'; main list"   # the fake docker answers: reachable anyway
  [ "$status" -eq 0 ]
}

@test "Docker missing or not running is said plainly" {
  run sand_eval 'PATH=/nonexistent; main list'
  [ "$status" -eq 1 ]; [[ "$output" == *"Docker is not installed"* ]]
  FAKE_DOCKER_FAIL='info*' run "$REPO_ROOT/bin/sand" list
  [ "$status" -eq 1 ]; [[ "$output" == *"Docker is not running"* ]]
  make_instance alpha
  FAKE_DOCKER_FAIL='container inspect*' run "$REPO_ROOT/bin/sand" list
  [ "$status" -eq 1 ]; [[ "$output" == *"Docker didn't answer"* ]]; [[ "$output" != *absent* ]]
}

make_bundle() { # includes [settings.env content] -> bundle path (home.tar.gz left out on purpose: the restore step fails)
  local b="$BATS_TEST_TMPDIR/bundle"; mkdir -p "$b"
  printf 'version=2\nname=src\nimage=ubuntu:26.04\nincludes=%s\n' "$1" >"$b/manifest"
  printf '%s\n' "${2:-$(printf 'BASE_IMAGE="ubuntu:26.04"\nFAMILY="apt"\nNET="nolan"\nPORTS="3000"')}" >"$b/settings.env"
  tar -C "$b" -cf "$BATS_TEST_TMPDIR/x.sand" .; echo "$BATS_TEST_TMPDIR/x.sand"
}

@test "importing a bundle never runs code from its settings" {
  local pwned="$BATS_TEST_TMPDIR/PWNED"
  run "$REPO_ROOT/bin/sand" import "$(make_bundle settings "touch $pwned")" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"not valid"* ]]; [ ! -e "$pwned" ]
  [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
  run "$REPO_ROOT/bin/sand" import "$(make_bundle settings "EVIL=\"x\"")" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"unknown setting 'EVIL'"* ]]
  run "$REPO_ROOT/bin/sand" import "$(make_bundle settings 'AGENTS="$(touch '"$pwned"')"')" -n copy
  [ ! -e "$pwned" ]
}

@test "settings files are read as data, never run" {
  local pwned="$BATS_TEST_TMPDIR/PWNED"
  make_instance alpha "touch $pwned"
  run "$REPO_ROOT/bin/sand" up -n alpha
  [ "$status" -ne 0 ]; [[ "$output" == *"damaged"* ]]; [ ! -e "$pwned" ]
  run "$REPO_ROOT/bin/sand" list
  [ "$status" -eq 0 ]; [[ "$output" == *"alpha"*"damaged"* ]]; [ ! -e "$pwned" ]
  make_instance beta 'PORTS="$(touch '"$pwned"')"'
  run sand_eval 'NAME=other; ports_taken_elsewhere'
  [ ! -e "$pwned" ]
}

@test "a failed import removes what it created, so it can be retried" {
  run "$REPO_ROOT/bin/sand" import "$(make_bundle 'settings home')" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"did not finish"* ]]
  [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
  grep -q "volume rm sand-copy-home" "$FAKE_DOCKER_LOG"
}

@test "a finished import keeps its settings" {
  run "$REPO_ROOT/bin/sand" import "$(make_bundle settings)" -n copy
  [ "$status" -eq 0 ]; [ -f "$SAND_CONFIG_DIR/instances/copy.env" ]
  ! grep -q "volume rm" "$FAKE_DOCKER_LOG"
}

@test "settings values are checked, in a bundle and on disk" {
  for bad in 'NET="wide"' 'GPU="maybe"' 'PORTS="3000;rm"' 'SSH_PORT="99999"' 'CPUS="4 cores"' 'MEMORY="lots"' \
             'BASE_IMAGE="ubuntu; rm -rf /"' 'FAMILY="../x"' 'AGENTS="claude; reboot"' 'VPN="evilvpn"' \
             'VPN_TYPE="ipsec"' 'WG_ADDRESSES="1.2.3.4 && x"' 'SECRET_STORE="cloud"' 'SECRET_KEYS="OTHER"'; do
    run "$REPO_ROOT/bin/sand" import "$(make_bundle settings "$bad")" -n copy
    [ "$status" -ne 0 ] || { echo "accepted: $bad"; false; }
    [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
    make_instance alpha "$bad"
    run "$REPO_ROOT/bin/sand" up -n alpha
    [[ "$output" == *"damaged"* ]] || { echo "loaded: $bad"; false; }
  done
  make_instance alpha 'VPN="private internet access"' 'CPUS="1.5"' 'MEMORY="512m"' 'SSH_PORT="2222"' 'SSH_ACCESS="yes"'
  run sand_eval 'NAME=alpha; load_cfg; echo "$VPN|$CPUS"'
  [ "$output" = "private internet access|1.5" ]
}

@test "a bundle may hold only its own files" {
  local b="$BATS_TEST_TMPDIR/evil"; mkdir -p "$b/sub"
  printf 'version=2\nname=src\nincludes=settings\n' >"$b/manifest"
  printf 'BASE_IMAGE="ubuntu:26.04"\n' >"$b/settings.env"
  : >"$b/sub/x"
  tar -C "$b" -cf "$BATS_TEST_TMPDIR/extra.sand" .
  run "$REPO_ROOT/bin/sand" import "$BATS_TEST_TMPDIR/extra.sand" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"unexpected files"* ]]
  rm -rf "$b/sub"; ln -s /etc/passwd "$b/home.tar.gz"
  tar -C "$b" -cf "$BATS_TEST_TMPDIR/link.sand" .
  run "$REPO_ROOT/bin/sand" import "$BATS_TEST_TMPDIR/link.sand" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"unexpected files"* ]]
  rm -f "$b/home.tar.gz"
  tar -C "$b" -cf "$BATS_TEST_TMPDIR/up.sand" . -P --transform 's#^\./settings.env#../escaped#'
  run "$REPO_ROOT/bin/sand" import "$BATS_TEST_TMPDIR/up.sand" -n copy
  [ "$status" -ne 0 ]; [ ! -e "$BATS_TEST_TMPDIR/escaped" ]
}

@test "a bundle's credentials must be known keys" {
  local b="$BATS_TEST_TMPDIR/bundle"
  make_bundle 'settings vpn' 'VPN="mullvad"' >/dev/null
  printf 'EVIL=eA==\n' >"$b/secrets.env"; tar -C "$b" -cf "$BATS_TEST_TMPDIR/x.sand" .
  SAND_SECRET_STORE=plain run "$REPO_ROOT/bin/sand" import "$BATS_TEST_TMPDIR/x.sand" -n copy
  [ "$status" -ne 0 ]; [[ "$output" == *"unknown credential 'EVIL'"* ]]
  [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
}

@test "the firewall label is passed as an argument, never into a shell command" {
  make_instance alpha
  run sand_eval "NAME=alpha; load_cfg; VPN=\"x'; touch $BATS_TEST_TMPDIR/PWNED; '\"; firewall nolan"
  [ ! -e "$BATS_TEST_TMPDIR/PWNED" ]
  grep -q 'sh -c mkdir -p /run/sand && printf "%s\\n" "$1" >/run/sand/net sh nolan' "$FAKE_DOCKER_LOG"
}

last_firewall() { grep -o 'firewall.sh [^ ]* [a-z]*' "$FAKE_DOCKER_LOG" | tail -1 | awk '{print $NF}'; }

@test "a failed update puts the strict firewall back" {
  make_instance alpha 'NET="strict"'
  FAKE_DOCKER_FAIL='*sand-agent update*' run "$REPO_ROOT/bin/sand" update -n alpha
  [ "$status" -ne 0 ]; [[ "$output" == *"restoring strict"* ]]
  [ "$(last_firewall)" = strict ]
}

@test "a strict firewall that can't be restored stops the container" {
  make_instance alpha 'NET="strict"'
  FAKE_DOCKER_FAIL='*sand-init*' run "$REPO_ROOT/bin/sand" up -n alpha
  [ "$status" -ne 0 ]; [ "$(last_firewall)" = strict ]
  : >"$FAKE_DOCKER_LOG"
  FAKE_DOCKER_FAIL='*firewall.sh*strict*' run sand_eval 'NAME=alpha; load_cfg; FIREWALL_RELAXED=1; restore_firewall'
  grep -q "stop -t 3 sand-alpha" "$FAKE_DOCKER_LOG"
}

@test "a working update ends on the strict firewall" {
  make_instance alpha 'NET="strict"'
  run "$REPO_ROOT/bin/sand" update -n alpha
  [ "$status" -eq 0 ]; [ "$(last_firewall)" = strict ]
  [[ "$output" != *"restoring"* ]]
}

@test "commands check the container and their input before acting" {
  run "$REPO_ROOT/bin/sand" ports -n ghost
  [ "$status" -eq 1 ]; [[ "$output" == *"sand setup -n ghost"* ]]
  make_instance alpha
  run "$REPO_ROOT/bin/sand" down -n alpha
  [ "$status" -eq 0 ]; [[ "$output" == *"was not running"* ]]
  ! grep -q "docker stop" "$FAKE_DOCKER_LOG"
  run "$REPO_ROOT/bin/sand" cp-in "$BATS_TEST_TMPDIR/missing" -n alpha
  [ "$status" -eq 1 ]; [[ "$output" == *"No such file"* ]]
  ! grep -qE "docker (build|create|start)" "$FAKE_DOCKER_LOG"
}

@test "a container started outside sand gets its firewall before use" {
  make_instance alpha 'NET="strict"'
  FAKE_DOCKER_RUNNING=1 FAKE_DOCKER_FAIL='exec*test -f /run/sand/net*' run "$REPO_ROOT/bin/sand" shell -n alpha
  [ "$status" -eq 0 ]; [[ "$output" == *"started without its firewall"* ]]
  [ "$(last_firewall)" = strict ]
  : >"$FAKE_DOCKER_LOG"
  FAKE_DOCKER_RUNNING=1 run "$REPO_ROOT/bin/sand" shell -n alpha
  [ "$status" -eq 0 ]; ! grep -q firewall.sh "$FAKE_DOCKER_LOG"
  run sand_eval 'NAME=alpha; load_cfg; run_args'
  [[ "$output" == *"/run/sand:size=64k"* ]]
}

@test "export never writes logins unencrypted without being told, and works without a terminal" {
  make_instance alpha
  cd "$BATS_TEST_TMPDIR"
  run "$REPO_ROOT/bin/sand" export -n alpha </dev/null
  [ "$status" -eq 1 ]; [[ "$output" == *"unencrypted"*"--encrypt"* ]]; ! ls ./*.sand* 2>/dev/null
  run "$REPO_ROOT/bin/sand" export -n alpha --with-vpn --unencrypted
  [ "$status" -eq 2 ]
  run "$REPO_ROOT/bin/sand" export -n alpha --no-home plain.sand </dev/null
  [ "$status" -eq 0 ]; [ "$(head -c 8 plain.sand | tr -d '\0')" != Salted__ ]
  run "$REPO_ROOT/bin/sand" export -n alpha --unencrypted open.sand </dev/null
  [ "$status" -eq 0 ]; tar -tf open.sand | grep -q home.tar.gz
  SAND_BUNDLE_PASSPHRASE=short run "$REPO_ROOT/bin/sand" export -n alpha box.sand </dev/null
  [ "$status" -ne 0 ]
  SAND_BUNDLE_PASSPHRASE=correct-horse run "$REPO_ROOT/bin/sand" export -n alpha box.sand </dev/null
  [ "$status" -eq 0 ]; [ -f box.sand.enc ]; [ "$(head -c 8 box.sand.enc)" = Salted__ ]
  # and back
  echo wrong-horse >pass
  run "$REPO_ROOT/bin/sand" import box.sand.enc -n copy --passphrase-file pass </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"wrong passphrase"* ]]; [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
  echo correct-horse >pass
  run "$REPO_ROOT/bin/sand" import box.sand.enc -n copy --passphrase-file pass </dev/null
  [ "$status" -eq 0 ]; [ -f "$SAND_CONFIG_DIR/instances/copy.env" ]
  run "$REPO_ROOT/bin/sand" import box.sand.enc -n other </dev/null
  [ "$status" -ne 0 ]; [[ "$output" == *"passphrase"* ]]
}

@test "a wrong passphrase that gets past openssl's padding check still says wrong passphrase" {
  cd "$BATS_TEST_TMPDIR"
  {
    printf 'Salted__\x01\x23\x45\x67\x89\xab\xcd\xef'
    printf 'not a bundle\n' |
      openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -S 0123456789abcdef -pass pass:correct-horse
  } >box.sand.enc

  # with this salt, "wrong-406" decrypts without an openssl error, into garbage
  echo wrong-406 >pass
  run "$REPO_ROOT/bin/sand" import box.sand.enc -n copy --passphrase-file pass </dev/null

  [ "$status" -ne 0 ]
  [[ "$output" == *"wrong passphrase"* ]]
  [ ! -e "$SAND_CONFIG_DIR/instances/copy.env" ]
}

@test "no colour codes unless on a terminal, and data alone on stdout" {
  unset NO_COLOR
  make_instance alpha 'PORTS="3000 3100:4000"'
  run "$REPO_ROOT/bin/sand" frobnicate
  [[ "$output" != *$'\e['* ]]
  run "$REPO_ROOT/bin/sand" down -n alpha
  [[ "$output" != *$'\e['* ]]; [[ "$output" == *"was not running"* ]]
  out="$("$REPO_ROOT/bin/sand" ports -n alpha 2>/dev/null)"
  [ "$out" = "$(printf '  http://localhost:3000\n  http://localhost:3100  → container :4000')" ]
  out="$("$REPO_ROOT/bin/sand" down -n alpha 2>/dev/null)"
  [ -z "$out" ]
  run "$REPO_ROOT/bin/sand" help
  [[ "$output" != *$'\e['* ]]
}

@test "list: JSON for scripts, names only, and columns that fit" {
  make_instance alpha 'AGENTS="claude codex gemini"' 'PORTS="3000-3010 8080"'
  make_instance a-much-longer-container-name 'VPN="mullvad"'
  make_instance broken 'NET="wide"'
  run "$REPO_ROOT/bin/sand" list --json
  [ "$status" -eq 0 ]
  run python3 -I -c 'import json, sys
d = {c["name"]: c for c in json.loads(sys.argv[1])}
a = d["alpha"]
assert a["agents"] == ["claude", "codex", "gemini"] and a["ports"] == ["3000-3010", "8080"], a
assert a["vpn"] is None and a["status"] == "absent" and a["network"] == "nolan", a
assert d["a-much-longer-container-name"]["vpn"] == "mullvad"
assert "NET" in d["broken"]["error"]
print("ok")' "$output"
  [ "$output" = ok ]
  run "$REPO_ROOT/bin/sand" list -q
  [ "$output" = "$(printf 'a-much-longer-container-name\nalpha\nbroken')" ]
  run "$REPO_ROOT/bin/sand" list
  # every row's IMAGE column starts where the header's does
  col="$(awk 'NR==1 {print index($0, "IMAGE")}' <<<"$output")"
  [ "$(awk -v c="$col" 'NR>1 && $1!="broken" && substr($0, c, 7)!="ubuntu:" {bad=1} END {print bad+0}' <<<"$output")" = 0 ]
  run "$REPO_ROOT/bin/sand" list --json -q --bogus
  [ "$status" -eq 2 ]
}

@test "SAND_DEBUG=1 traces with file and line" {
  SAND_DEBUG=1 run "$REPO_ROOT/bin/sand" version
  [ "$status" -eq 0 ]; [[ "$output" == *"+ cli.sh:"* ]]
}

@test "an unexpected failure says which step failed and where" {
  make_instance alpha
  FAKE_DOCKER_FAIL='network create*' run "$REPO_ROOT/bin/sand" up -n alpha
  [ "$status" -ne 0 ]
  [[ "$output" == *'sand up stopped: "docker network create'*'at lib/container.sh:'* ]]
  [[ "$output" == *"SAND_DEBUG=1"* ]]
  [ "$(grep -c 'stopped:' <<<"$output")" = 1 ]
  FAKE_DOCKER_FAIL='*sand-agent update*' run "$REPO_ROOT/bin/sand" update -n alpha
  [[ "$output" == *"Updating agents and tools failed"* ]]
}

@test "rebuild asks before dropping an imported snapshot" {
  make_instance alpha 'IMAGE="sand-snap:alpha"'
  run "$REPO_ROOT/bin/sand" rebuild -n alpha </dev/null
  [ "$status" -eq 1 ]; [[ "$output" == *"--yes"* ]]
  grep -q 'IMAGE="sand-snap:alpha"' "$SAND_CONFIG_DIR/instances/alpha.env"
  ! grep -q "docker build" "$FAKE_DOCKER_LOG"
  run "$REPO_ROOT/bin/sand" rebuild -n alpha --yes </dev/null
  [ "$status" -eq 0 ]; grep -q 'IMAGE=""' "$SAND_CONFIG_DIR/instances/alpha.env"
}

complete_sand() { # words... (the last one is being completed) -> COMPREPLY, one per line
  bash -c 'source <("$1" completion bash); shift; COMP_WORDS=(sand "$@"); COMP_CWORD=$#; _sand; printf "%s\n" "${COMPREPLY[@]}"' _ "$REPO_ROOT/bin/sand" "$@"
}

@test "shell completion: commands, options, container names" {
  make_instance alpha; make_instance beta
  run "$REPO_ROOT/bin/sand" completion bash
  [ "$status" -eq 0 ]; bash -n <<<"$output"
  run complete_sand de
  [ "$output" = "$(printf 'destroy')" ]
  run complete_sand up -n ""
  [ "$output" = "$(printf 'alpha\nbeta')" ]
  run complete_sand export --no
  [ "$output" = "$(printf -- '--no-home\n--no-system')" ]
  run complete_sand -n alpha rebuild --i
  [ "$output" = "--image" ]
  run complete_sand build fe
  [ "$output" = fedora ]
  run "$REPO_ROOT/bin/sand" completion fish
  [ "$status" -eq 0 ]; [[ "$output" == *"__fish_use_subcommand -a 'list ls status'"* ]]
  run "$REPO_ROOT/bin/sand" completion zsh
  [ "$status" -eq 0 ]; [[ "$output" == *bashcompinit* ]]
  run "$REPO_ROOT/bin/sand" completion tcsh
  [ "$status" -eq 2 ]
}

@test "install.sh --help works piped into bash too" {
  run bash -s -- --help <"$REPO_ROOT/install.sh"
  [ "$status" -eq 0 ]; [[ "$output" == *"--version vX.Y.Z"* ]]
}

@test "importing an unencrypted bundle prints no shell warnings" {
  run "$REPO_ROOT/bin/sand" import "$(make_bundle settings)" -n copy
  [ "$status" -eq 0 ]; [[ "$output" != *"null byte"* ]]; [[ "$output" != *"warning:"* ]]
}

@test "a container is recreated only when its settings or image changed" {
  make_instance alpha
  hash="$(FAKE_DOCKER_RUNNING=1 sand_eval 'NAME=alpha; load_cfg; config_hash')"
  [ -n "$hash" ]
  FAKE_DOCKER_RUNNING=1 FAKE_DOCKER_HASH="$hash" run sand_eval 'NAME=alpha; load_cfg; create_or_start'
  [ "$status" -eq 0 ]; ! grep -q "rm -f sand-alpha" "$FAKE_DOCKER_LOG"
  : >"$FAKE_DOCKER_LOG"
  FAKE_DOCKER_RUNNING=1 FAKE_DOCKER_HASH=stale run sand_eval 'NAME=alpha; load_cfg; create_or_start'
  [ "$status" -eq 0 ]; [[ "$output" == *"recreating container"* ]]; grep -q "rm -f sand-alpha" "$FAKE_DOCKER_LOG"
  # a changed setting changes the hash
  other="$(FAKE_DOCKER_RUNNING=1 sand_eval 'NAME=alpha; load_cfg; MEMORY=2g; config_hash')"
  [ "$other" != "$hash" ]
}

@test "setup --defaults creates a working container without asking anything" {
  run "$REPO_ROOT/bin/sand" setup -n box --defaults </dev/null
  [ "$status" -eq 0 ]; [[ "$output" == *"Container 'box' is ready"* ]]
  run sand_eval 'NAME=box; load_cfg; echo "$NET $BASE_IMAGE $FAMILY $SSH_ACCESS"'
  [ "$output" = "nolan ubuntu:26.04 apt no" ]
  grep -q "docker build" "$FAKE_DOCKER_LOG"
  grep -q "docker create .*--cap-drop ALL" "$FAKE_DOCKER_LOG"
  grep -q "sand-agent sync" "$FAKE_DOCKER_LOG"
  [ "$(last_firewall)" = nolan ]
}

@test "sand code opens the editor on the container over SSH" {
  export HOME="$BATS_TEST_TMPDIR/h"; mkdir -p "$HOME/.ssh" "$BATS_TEST_TMPDIR/ed"
  printf '#!/bin/sh\necho "$*" >>"%s/editor.log"\n' "$BATS_TEST_TMPDIR" >"$BATS_TEST_TMPDIR/ed/code"; chmod +x "$BATS_TEST_TMPDIR/ed/code"
  command -v ssh-keygen >/dev/null || skip "no ssh-keygen here"
  make_instance box 'SSH_ACCESS="yes"' 'SSH_PORT="2299"'
  PATH="$BATS_TEST_TMPDIR/ed:$PATH" SAND_EDITOR=code FAKE_DOCKER_RUNNING=1 run "$REPO_ROOT/bin/sand" code -n box work/app
  [ "$status" -eq 0 ]
  sleep 0.5   # the editor starts in the background
  grep -q -- "--install-extension ms-vscode-remote.remote-ssh" "$BATS_TEST_TMPDIR/editor.log"
  grep -q -- "--folder-uri vscode-remote://ssh-remote+sand-box/home/dev/work/app" "$BATS_TEST_TMPDIR/editor.log"
  grep -q "^Host sand-box" "$HOME/.ssh/config"
}

@test "exec ends with the inner command's status, quietly" {
  make_instance alpha
  FAKE_DOCKER_RUNNING=1 FAKE_DOCKER_FAIL='exec -i -u dev -w /home/dev/work sand-alpha false' run "$REPO_ROOT/bin/sand" exec -n alpha false
  [ "$status" -eq 1 ]; [[ "$output" != *"stopped:"* ]]
}

@test "an image build is quiet, logs everything, and shows the log's end when it fails" {
  run "$REPO_ROOT/bin/sand" setup -n box --defaults </dev/null
  [ "$status" -eq 0 ]
  grep -q "docker build --progress=plain" "$FAKE_DOCKER_LOG"
  [ -f "$SAND_CONFIG_DIR/logs/build-sand-ubuntu-26.04.log" ]
  FAKE_DOCKER_FAIL='build *' run "$REPO_ROOT/bin/sand" build -n box
  [ "$status" -eq 1 ]
  [[ "$output" == *"the last lines of $SAND_CONFIG_DIR/logs/build-sand-ubuntu-26.04.log"* ]]
  [[ "$output" == *"   fake failure"* ]]
  [[ "$output" == *"full output: $SAND_CONFIG_DIR/logs/"* ]]
  : >"$FAKE_DOCKER_LOG"
  SAND_DEBUG=1 run "$REPO_ROOT/bin/sand" build -n box
  grep -q "docker build -t" "$FAKE_DOCKER_LOG"
  ! grep -q -- "--progress=plain" "$FAKE_DOCKER_LOG"
}

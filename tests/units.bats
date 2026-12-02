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
  run sand_eval 'offset_ports "3000-3002 8080" 100'; [ "$output" = "3100-3102:3000-3002 8180:8080" ]
  run sand_eval 'host_ports_of "3100-3102:3000-3002" | paste -sd, -'; [ "$output" = 3100,3101,3102 ]
}

@test "suggested ports avoid ports in use elsewhere" {
  make_instance other 'PORTS="3000-3010 4000 5000 5173 8000 8080 8888"'
  run sand_eval 'NAME=new; listening_ports() { :; }; suggest_ports'
  [ "$output" = "3100-3110:3000-3010 4100:4000 5100:5000 5273:5173 8100:8000 8180:8080 8988:8888" ]
}

@test "settings survive quotes, dollars and backticks" {
  run sand_eval 'NAME=t; load_cfg; AGENTS="a \"b\" \$HOME \`x\`"; save_cfg; AGENTS=; load_cfg; printf "%s" "$AGENTS"'
  [ "$output" = 'a "b" $HOME `x`' ]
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

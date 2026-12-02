#!/usr/bin/env bats
# Secret storage: file backends round-trip, wrong passphrases fail, runtime files are private and temporary.
load helpers
setup() { common_setup; export SAND_SECRET_PASSPHRASE=correct-horse-battery; }

roundtrip() { # backend
  sand_eval "NAME=t; load_cfg; SECRET_STORE=$1
    secret_put WIREGUARD_PRIVATE_KEY 'abcd+/=='; secret_put WG_CONF \$'[Interface]\nPrivateKey = x=\n'
    secrets_commit; SECRET_CACHE_FOR=''
    [ \"\$(secret_get WIREGUARD_PRIVATE_KEY)\" = 'abcd+/==' ] && [ \"\$(secret_get WG_CONF)\" = \$'[Interface]\nPrivateKey = x=' ] && echo same"
}

@test "passphrase store round-trips and hides the value" {
  run roundtrip passphrase; [ "$output" = same ]
  ! grep -q 'abcd' "$SAND_CONFIG_DIR/secrets/t.enc"
  [ "$(stat -c %a "$SAND_CONFIG_DIR/secrets/t.enc")" = 600 ]
}

@test "plain store round-trips with mode 600" {
  run roundtrip plain; [ "$output" = same ]
  [ "$(stat -c %a "$SAND_CONFIG_DIR/secrets/t.env")" = 600 ]
  [ "$(stat -c %a "$SAND_CONFIG_DIR/secrets")" = 700 ]
}

@test "a wrong passphrase does not unlock" {
  roundtrip passphrase
  SAND_SECRET_PASSPHRASE=wrong run sand_eval 'NAME=t; SECRET_STORE=passphrase SECRET_KEYS=WIREGUARD_PRIVATE_KEY; secret_get WIREGUARD_PRIVATE_KEY'
  [ "$status" -ne 0 ]; [[ "$output" == *"wrong passphrase"* ]]
}

@test "runtime secret files are private and cleared" {
  run sand_eval 'NAME=t; SECRET_STORE=plain; secret_put WIREGUARD_PRIVATE_KEY k1; secret_put OPENVPN_PASSWORD p1; secrets_commit
    runtime_secrets_write; d="$(runtime_dir)"
    stat -c "%a %n" "$d" "$d"/* | sed "s#$d#D#"
    runtime_secrets_clear; ls -A "$d" | wc -l'
  [[ "$output" == *"700 D"* ]]
  [[ "$output" == *"600 D/wireguard_private_key"* ]]
  [[ "$output" == *"600 D/openvpn_password"* ]]
  [ "${lines[-1]}" = 0 ]
}

@test "deleting secrets removes every file" {
  roundtrip passphrase; roundtrip plain
  run sand_eval 'NAME=t; SECRET_KEYS="WIREGUARD_PRIVATE_KEY WG_CONF"; secrets_delete; ls -A "$SECRETS_DIR" | wc -l'
  [ "$output" = 0 ]
}

@test "SAND_SECRET_STORE forces a backend" {
  SAND_SECRET_STORE=plain run sand_eval choose_secret_backend
  [ "$output" = plain ]
}

@test "a failed save keeps the previous credentials" {
  roundtrip plain
  mkdir -p "$BATS_TEST_TMPDIR/bin"; printf '#!/bin/sh\nexit 1\n' >"$BATS_TEST_TMPDIR/bin/secret-tool"; chmod +x "$BATS_TEST_TMPDIR/bin/secret-tool"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" DBUS_SESSION_BUS_ADDRESS=x run sand_eval 'NAME=t; SECRET_STORE=secret-tool SECRET_KEYS="WIREGUARD_PRIVATE_KEY WG_CONF"
    secret_put WIREGUARD_PRIVATE_KEY new; secrets_commit'
  [ "$status" -ne 0 ]; [[ "$output" == *"Could not save"* ]]
  run sand_eval 'NAME=t; SECRET_STORE=plain SECRET_KEYS="WIREGUARD_PRIVATE_KEY WG_CONF"; secret_get WIREGUARD_PRIVATE_KEY'
  [ "$output" = 'abcd+/==' ]
}

@test "switching stores removes the old store's copy" {
  roundtrip plain; roundtrip passphrase
  [ -f "$SAND_CONFIG_DIR/secrets/t.enc" ]; [ ! -e "$SAND_CONFIG_DIR/secrets/t.env" ]
}

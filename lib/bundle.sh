# Export / import a container as a portable bundle.
# shellcheck shell=bash

BUNDLE_VERSION=2
RESTART_ON_EXIT=""
IMPORTING=""   # set while an import is half done: cleanup removes what it created

# The bundle passphrase, for scripts: --passphrase-file F (first line), else SAND_BUNDLE_PASSPHRASE
PASS_FILE=""
given_passphrase() { # -> passphrase on stdout, or fails when none was given
  if [ -n "$PASS_FILE" ]; then
    [ -r "$PASS_FILE" ] || die "Can't read the passphrase file $PASS_FILE"
    head -n1 "$PASS_FILE" | tr -d '\r\n'
  elif [ -n "${SAND_BUNDLE_PASSPHRASE:-}" ]; then printf '%s' "$SAND_BUNDLE_PASSPHRASE"
  else return 1; fi
}

ask_passphrase() { # [twice] -> passphrase on stdout (given, or typed in the terminal)
  local a b
  if a="$(given_passphrase)"; then
    [ "${1:-}" != twice ] || [ ${#a} -ge 8 ] || { echo "Use a passphrase of at least 8 characters" >&2; return 1; }
    printf '%s\n' "$a"; return 0
  fi
  { : </dev/tty; } 2>/dev/null || { echo "No terminal to ask for the passphrase: use --passphrase-file or SAND_BUNDLE_PASSPHRASE" >&2; return 1; }
  IFS= read -r -s -p "Bundle passphrase: " a </dev/tty; echo >/dev/tty
  if [ "${1:-}" = twice ]; then
    IFS= read -r -s -p "Repeat passphrase: " b </dev/tty; echo >/dev/tty
    [ "$a" = "$b" ] || { echo "Passphrases do not match" >&2; return 1; }
    [ ${#a} -ge 8 ] || { echo "Use at least 8 characters" >&2; return 1; }
  fi
  printf '%s\n' "$a"
}

help_export() {
  cat <<'EOF'
Without options, a terminal asks what to include and whether to encrypt. With any of these
options (or without a terminal) nothing is asked:
  --no-home              leave out the home volume (files, logins, agents)
  --no-system            leave out the system snapshot (packages installed with sudo)
  --with-vpn             include the VPN credentials (always encrypted)
  --encrypt              encrypt with a passphrase (AES-256)
  --unencrypted          don't encrypt, even though the home volume holds your logins
  --passphrase-file F    read the passphrase from the first line of F
                         (or set SAND_BUNDLE_PASSPHRASE)
A bundle with the home volume or VPN credentials is only written unencrypted with --unencrypted.
FILE defaults to ./<name>-<date>.sand (.enc when encrypted).
EOF
}

help_import() {
  echo "Encrypted bundles ask for their passphrase, or read it from --passphrase-file F"
  echo "(first line) or SAND_BUNDLE_PASSPHRASE. -n NAME imports under another name."
  echo "Import bundles only from people you trust: a system snapshot runs as given."
}

cmd_export() { # [file] [options]
  local inc_home=1 inc_image=1 inc_vpn=0 encrypt="" asked=0 out=""
  PASS_FILE=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-home) inc_home=0; asked=1 ;;
      --no-system) inc_image=0; asked=1 ;;
      --with-vpn) inc_vpn=1; asked=1 ;;
      --encrypt) encrypt=1; asked=1 ;;
      --unencrypted) encrypt=0; asked=1 ;;
      --passphrase-file) [ -n "${2:-}" ] || usage_error "--passphrase-file needs a file"; PASS_FILE="$2"; shift ;;
      --passphrase-file=*) PASS_FILE="${1#*=}" ;;
      --) shift; [ $# -le 1 ] || usage_error "Too many arguments"; out="${1:-}"; break ;;
      -*) usage_error "Unknown option: $1" ;;
      *) [ -z "$out" ] || usage_error "Only one file at a time"; out="$1" ;;
    esac
    shift
  done
  [ "$inc_vpn" = 0 ] || [ "$encrypt" != 0 ] || usage_error "VPN credentials are always encrypted: drop --unencrypted or --with-vpn"
  resolve_name; lock_instance; require_cfg
  [ "$inc_vpn" = 0 ] || use_vpn || die "'$NAME' has no VPN credentials to export"
  if [ $asked = 0 ] && is_tty; then
    local labels=("Home: files, logins, installed agents & tools" "System snapshot: packages installed with sudo (exact replica, larger)")
    local pre="1 1"
    use_vpn && { labels+=("VPN credentials (forces encryption)"); pre+=" 0"; }
    ui_multi "What should the bundle contain? (settings are always included)" "$pre" "${labels[@]}"
    inc_home="${UI_CHECKED[0]}"; inc_image="${UI_CHECKED[1]}"; use_vpn && inc_vpn="${UI_CHECKED[2]}"
    echo
    if [ "$inc_vpn" = 1 ]; then encrypt=1
    elif ui_confirm "Encrypt the bundle with a passphrase? (recommended: it contains your logins)" y; then encrypt=1
    else encrypt=0; fi
  fi
  [ "$inc_vpn" = 0 ] || encrypt=1
  if [ -z "$encrypt" ]; then   # nothing asked and nothing said: logins are never written unencrypted silently
    if [ "$inc_home" = 0 ]; then encrypt=0
    elif given_passphrase >/dev/null; then encrypt=1
    else die "The bundle would hold your logins (the home volume) unencrypted. Pass --encrypt with --passphrase-file or SAND_BUNDLE_PASSPHRASE, --no-home, or --unencrypted"; fi
  fi
  if [ "$encrypt" = 1 ]; then SAND_PASS="$(ask_passphrase twice)" || die "No passphrase set"; export SAND_PASS; fi
  exists || inc_image=0

  out="${out:-$PWD/$NAME-$(date +%Y%m%d-%H%M).sand}"
  [ "$encrypt" = 1 ] && [[ "$out" != *.enc ]] && out="$out.enc"
  local work; work="$(mktemp -d "$(realpath_f "$(dirname "$out")")/.sand-export.XXXXXX")"
  TMP_DIRS+=("$work")

  local was_running=0; running && was_running=1
  if exists; then info "Stopping '$NAME' for a consistent snapshot"; docker stop -t 3 "$(cname)" >/dev/null; fi
  [ $was_running = 1 ] && RESTART_ON_EXIT=1

  local includes="settings"
  grep -v -e '^IMAGE=' -e '^SECRET_' "$(cfg_file)" >"$work/settings.env"
  if [ "$inc_home" = 1 ]; then
    info "Saving home volume"
    docker run --rm -u root -v "$(vname):/home/dev:ro" --network none --entrypoint tar "$(iname)" \
      --numeric-owner -C /home/dev -czf - . >"$work/home.tar.gz"
    includes+=" home"
  fi
  if [ "$inc_image" = 1 ]; then
    info "Saving system snapshot (docker commit + save: this can take a few minutes)"
    local snap="sand-snap:export-$NAME"
    docker commit "$(cname)" "$snap" >/dev/null
    docker save "$snap" | gzip -1 >"$work/image.tar.gz"
    docker rmi "$snap" >/dev/null 2>&1 || true
    echo "$snap" >"$work/image.tag"
    includes+=" image"
  fi
  if [ "$inc_vpn" = 1 ]; then
    secrets_load
    local k; ( umask 077; for k in $SECRET_KEYS; do printf '%s=%s\n' "$k" "$(printf '%s' "${SECRET_CACHE[$k]}" | b64enc)"; done >"$work/secrets.env" )
    includes+=" vpn"
  fi
  printf 'version=%s\nname=%s\nimage=%s\ncreated=%s\nincludes=%s\n' \
    "$BUNDLE_VERSION" "$NAME" "$BASE_IMAGE" "$(date -u +%FT%TZ)" "$includes" >"$work/manifest"

  info "Writing bundle"
  if [ "$encrypt" = 1 ]; then
    tar -C "$work" -cf - . | openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass env:SAND_PASS >"$out"
  else
    tar -C "$work" -cf "$out" .
  fi
  chmod 600 "$out"
  RESTART_ON_EXIT=""
  [ $was_running = 1 ] && { bring_up; finish_up; }
  ok "Exported '$NAME' ($includes) → $out ($(du -h "$out" | cut -f1))"
  echo "   On another computer with sand installed: sand import $(basename "$out") [-n new-name]"
}

# A bundle is a flat tar of known regular files (it may come from anyone): nothing else is unpacked
BUNDLE_FILES="manifest settings.env home.tar.gz image.tar.gz image.tag secrets.env"
bundle_members_ok() { # tar file -> 0 if it holds only BUNDLE_FILES (and ./)
  local m types
  while IFS= read -r m; do
    m="${m#./}"
    [ -z "$m" ] || [[ " $BUNDLE_FILES " == *" $m "* ]] || return 1
  done < <(tar -tf "$1" 2>/dev/null || echo /invalid)
  # only regular files and the top directory: no links, devices or other folders
  types="$(tar -tvf "$1" 2>/dev/null | cut -c1 | sort -u | tr -d '\n')"
  [[ "$types" =~ ^d?-$|^-d?$ ]]
}

import_rollback() { # an import failed or was interrupted: remove what it created, so it can be retried
  warn "Import of '$NAME' did not finish: removing what it created"
  docker volume rm "$(vname)" >/dev/null 2>&1 || true
  [ -z "$IMAGE" ] || docker image rm "$IMAGE" >/dev/null 2>&1 || true
  secrets_delete 2>/dev/null || true
  rm -f "$(cfg_file)"
}

cmd_import() { # file [--passphrase-file F]
  local file=""
  PASS_FILE=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --passphrase-file) [ -n "${2:-}" ] || usage_error "--passphrase-file needs a file"; PASS_FILE="$2"; shift ;;
      --passphrase-file=*) PASS_FILE="${1#*=}" ;;
      -*) usage_error "Unknown option: $1" ;;
      *) [ -z "$file" ] || usage_error "Only one bundle at a time"; file="$1" ;;
    esac
    shift
  done
  [ -n "$file" ] || usage_error "Missing the bundle to import"
  [ -f "$file" ] || die "No such file: $file"
  local work; work="$(mktemp -d "$(dirname "$(realpath_f "$file")")/.sand-import.XXXXXX")"
  TMP_DIRS+=("$work")

  local tarfile="$file"
  if [ "$(head -c 8 "$file" | tr -d '\0')" = "Salted__" ]; then
    info "Decrypting bundle"
    SAND_PASS="$(ask_passphrase)" || die "No passphrase given"; export SAND_PASS
    tarfile="$work/bundle.tar"
    openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:SAND_PASS <"$file" >"$tarfile" 2>/dev/null \
      || die "Could not decrypt (wrong passphrase?)"

    # about 1 wrong passphrase in 256 still passes openssl's padding check and decrypts to garbage
    if ! tar -tf "$tarfile" >/dev/null 2>&1; then
      die "Could not decrypt (wrong passphrase?)"
    fi
  fi
  bundle_members_ok "$tarfile" || die "Not a sand bundle, or it holds unexpected files: $file"
  mkdir "$work/b"
  tar -C "$work/b" -xf "$tarfile" || die "Could not unpack $file"
  [ "$tarfile" = "$file" ] || rm -f "$tarfile"
  work="$work/b"
  [ -f "$work/manifest" ] || die "Not a sand bundle: $file"
  local m_name m_inc
  m_name="$(sed -n 's/^name=//p' "$work/manifest")"; m_inc="$(sed -n 's/^includes=//p' "$work/manifest")"
  NAME="${NAME:-$m_name}"; valid_name "$NAME" || die "Invalid name '$NAME'"
  lock_instance
  [ -f "$(cfg_file)" ] && die "A container named '$NAME' already exists here. Import under another name: sand import $file -n <new-name>"
  docker volume inspect "$(vname)" >/dev/null 2>&1 && die "Volume $(vname) already exists; pick another name with -n"

  # The bundle's settings are read as data and written out again by save_cfg: never sourced
  cfg_defaults
  [ -f "$work/settings.env" ] || die "Not a sand bundle (no settings): $file"
  parse_cfg "$work/settings.env" || die "The bundle's settings are not valid ($CFG_ERROR): nothing was imported"
  IMAGE="" SECRET_STORE="" SECRET_KEYS=""   # never taken from a bundle
  CONFIGURED=1

  info "Importing '$m_name' as '$NAME' ($m_inc)"
  IMPORTING=1
  save_cfg
  if [[ " $m_inc " == *" image "* ]]; then
    local tag; tag="$(cat "$work/image.tag" 2>/dev/null)"
    [[ "$tag" =~ ^sand-snap:export-[a-z0-9][a-z0-9_.-]*$ ]] || die "The bundle's system snapshot has an unexpected name: $tag"
    warn "The system snapshot runs as given: import bundles only from people you trust"
    info "Loading system snapshot"
    docker load -q -i "$work/image.tar.gz" >/dev/null
    IMAGE="sand-snap:$NAME"
    docker tag "$tag" "$IMAGE"; docker rmi "$tag" >/dev/null 2>&1 || true
  fi
  if [[ " $m_inc " == *" vpn "* ]]; then
    local k v l
    while IFS= read -r l; do
      [ -n "$l" ] || continue
      k="${l%%=*}" v="${l#*=}"
      is_secret_key "$k" || die "The bundle holds an unknown credential '$k': nothing more was imported"
      secret_put "$k" "$(b64dec <<<"$v")"
    done <"$work/secrets.env"
    SECRET_STORE="$(choose_secret_backend)"; secrets_commit
    ok "VPN credentials stored in: $(secret_store_label "$SECRET_STORE")"
  fi
  # Ports may clash with what's running on this computer
  local p busy=0 taken; taken="$(ports_taken_elsewhere)"
  for p in $(host_ports_of "$PORTS"); do grep -qx "$p" <<<"$taken" && { busy=1; break; }; done
  if [ $busy = 1 ]; then PORTS="$(suggest_ports)"; warn "Original ports are busy here; using: $PORTS"; fi
  if ssh_access_on && grep -qx "$SSH_PORT" <<<"$taken"; then
    SSH_PORT="$(suggest_ssh_port)"; warn "SSH port busy here; SSH access will use $SSH_PORT"
  fi
  save_cfg

  if [[ " $m_inc " == *" home "* ]]; then
    info "Restoring home volume"
    ensure_image
    docker volume create "$(vname)" >/dev/null
    docker run --rm -i -u root -v "$(vname):/home/dev" --network none --entrypoint tar "$(iname)" \
      --numeric-owner -C /home/dev -xzpf - <"$work/home.tar.gz"
  fi
  IMPORTING=""   # everything is stored: a failed start from here on is fixed with 'sand up'

  if use_vpn && [ -z "$SECRET_KEYS" ]; then
    warn "This container uses a VPN ($VPN) but the bundle has no credentials."
    echo "   Enter them with: sand setup -n $NAME"
    return 0
  fi
  bring_up; finish_up
  ok "Imported '$NAME'. Open it with: sand tui -n $NAME"
}

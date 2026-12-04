# Secret storage for VPN credentials. Secrets never go into the settings file or a container's
# environment (`docker inspect` would show them). Backends, best first:
#   secret-tool   Linux keyring (GNOME Keyring / KWallet over the Secret Service API)
#   keychain      macOS Keychain
#   dpapi         WSL: encrypted with the Windows user's DPAPI key (via powershell.exe)
#   passphrase    AES-256 file in ~/.config/sand/secrets, unlocked with a passphrase
#   plain         unencrypted 600 file; only with `sand setup --insecure-plain-secrets`
# Values are stored base64-encoded so multi-line secrets (WireGuard .conf files) survive.
# shellcheck shell=bash

SECRET_SERVICE="sand-cli"
declare -A PENDING_SECRETS=()   # key -> value, written by secrets_commit
declare -A SECRET_CACHE=()      # key -> value, filled by secrets_load
SECRET_CACHE_FOR=""

b64enc() { openssl base64 -A; }
b64dec() { openssl base64 -d -A; }

# ───────────────────────────── backend detection ─────────────────────────────
secret_backend_works() { # backend -> 0 if a store/read/delete round trip succeeds
  local b="$1" probe="sand-probe-$$-$RANDOM" got
  case "$b" in
    secret-tool)
      command -v secret-tool >/dev/null && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ] || return 1
      printf '%s' "$probe" | timeout 20 secret-tool store --label="$SECRET_SERVICE probe" service "$SECRET_SERVICE" instance __probe key probe 2>/dev/null || return 1
      got="$(timeout 10 secret-tool lookup service "$SECRET_SERVICE" instance __probe key probe 2>/dev/null)"
      secret-tool clear service "$SECRET_SERVICE" instance __probe key probe 2>/dev/null || true
      [ "$got" = "$probe" ] ;;
    keychain)
      is_macos && command -v security >/dev/null || return 1
      security add-generic-password -U -s "$SECRET_SERVICE" -a __probe -w "$probe" 2>/dev/null || return 1
      got="$(security find-generic-password -s "$SECRET_SERVICE" -a __probe -w 2>/dev/null)"
      security delete-generic-password -s "$SECRET_SERVICE" -a __probe >/dev/null 2>&1 || true
      [ "$got" = "$probe" ] ;;
    dpapi)
      is_wsl && command -v powershell.exe >/dev/null || return 1
      got="$(dpapi_protect <<<"$probe" | dpapi_unprotect)" && [ "$got" = "$probe" ] ;;
    passphrase) command -v openssl >/dev/null ;;
    plain) return 0 ;;
    *) return 1 ;;
  esac
}

choose_secret_backend() { # [--allow-plain] -> prints the backend to use
  local b
  if [ -n "${SAND_SECRET_STORE:-}" ]; then echo "$SAND_SECRET_STORE"; return; fi
  for b in secret-tool keychain dpapi passphrase; do
    secret_backend_works "$b" && { echo "$b"; return; }
  done
  [ "${1:-}" = --allow-plain ] && { echo plain; return; }
  die "No safe place to store VPN credentials: no keyring and no openssl. Install openssl, or re-run setup with --insecure-plain-secrets."
}

secret_store_label() {
  case "$1" in
    secret-tool) echo "system keyring" ;; keychain) echo "macOS Keychain" ;;
    dpapi) echo "Windows (DPAPI)" ;; passphrase) echo "passphrase-encrypted file" ;;
    plain) echo "PLAIN FILE (unencrypted)" ;; *) echo "none" ;;
  esac
}

# ───────────────────────────── WSL: Windows DPAPI ─────────────────────────────
dpapi_protect() { # stdin value -> encrypted blob (one line)
  powershell.exe -NoProfile -NonInteractive -Command \
    '$s=[Console]::In.ReadToEnd().TrimEnd("`r","`n"); ConvertTo-SecureString $s -AsPlainText -Force | ConvertFrom-SecureString' \
    2>/dev/null | tr -d '\r'
}
dpapi_unprotect() { # stdin blob -> value
  powershell.exe -NoProfile -NonInteractive -Command \
    '$b=[Console]::In.ReadToEnd().Trim(); $p=ConvertTo-SecureString $b; [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p))' \
    2>/dev/null | tr -d '\r'
}

dpapi_lines() { # protect|unprotect: "KEY=base64 value" lines <-> "KEY=DPAPI blob" lines, stdin to stdout
  local l k v
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    k="${l%%=*}" v="${l#*=}"
    if [ "$1" = protect ]; then
      printf '%s=%s\n' "$k" "$(b64dec <<<"$v" | dpapi_protect)"
    else
      printf '%s=%s\n' "$k" "$(dpapi_unprotect <<<"$v" | b64enc)"
    fi
  done
}

# ───────────────────────────── passphrase / plain files ─────────────────────────────
secret_file() { case "$1" in passphrase) echo "$SECRETS_DIR/$NAME.enc" ;; plain) echo "$SECRETS_DIR/$NAME.env" ;; dpapi) echo "$SECRETS_DIR/$NAME.dpapi" ;; esac; }

secret_passphrase() { # [new] -> prints the passphrase (env SAND_SECRET_PASSPHRASE for scripts/CI)
  if [ -n "${SAND_SECRET_PASSPHRASE:-}" ]; then printf '%s' "$SAND_SECRET_PASSPHRASE"; return; fi
  # Called inside $(...), so stdout is a pipe: the prompt uses /dev/tty, so that is what must be usable
  { : </dev/tty; } 2>/dev/null || die "The VPN credentials of '$NAME' are passphrase-protected: run in a terminal or set SAND_SECRET_PASSPHRASE"
  local a b
  if [ "${1:-}" = new ]; then
    while true; do
      IFS= read -r -s -p "New passphrase for the VPN credentials of '$NAME': " a </dev/tty; echo >/dev/tty
      IFS= read -r -s -p "Repeat passphrase: " b </dev/tty; echo >/dev/tty
      [ "$a" = "$b" ] && [ ${#a} -ge 8 ] && break
      warn "Passphrases must match and be at least 8 characters"
    done
  else
    IFS= read -r -s -p "Passphrase for the VPN credentials of '$NAME': " a </dev/tty; echo >/dev/tty
  fi
  SAND_SECRET_PASSPHRASE="$a"; printf '%s' "$a"
}

file_lines_read() { # backend -> "KEY=base64" lines
  local f; f="$(secret_file "$1")"; [ -f "$f" ] || return 0
  case "$1" in
    plain) cat "$f" ;;
    passphrase)
      local pass; pass="$(secret_passphrase)" || exit 1
      SAND_PASS="$pass" openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass env:SAND_PASS <"$f" 2>/dev/null \
        || die "Could not unlock the VPN credentials of '$NAME' (wrong passphrase?)" ;;
    dpapi) dpapi_lines unprotect <"$f" ;;
  esac
}

file_lines_write() { # backend <lines on stdin>
  local f lines; f="$(secret_file "$1")"; lines="$(cat)"
  mkdir -p "$SECRETS_DIR"; chmod 700 "$SECRETS_DIR"
  ( umask 077
    case "$1" in
      plain) printf '%s\n' "$lines" >"$f" ;;
      passphrase)
        local pass; pass="$(secret_passphrase new)" || exit 1
        printf '%s\n' "$lines" | SAND_PASS="$pass" openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -pass env:SAND_PASS >"$f.tmp" && mv "$f.tmp" "$f" ;;
      dpapi)
        dpapi_lines protect <<<"$lines" >"$f.tmp" && mv "$f.tmp" "$f" ;;
    esac )
}

# ───────────────────────────── public API ─────────────────────────────
secret_put() { PENDING_SECRETS["$1"]="$2"; }   # key value (stored by secrets_commit)

secrets_commit() { # writes PENDING_SECRETS to SECRET_STORE, then removes this container's previous secrets
  [ ${#PENDING_SECRETS[@]} -gt 0 ] || return 0
  local k keys=""
  for k in "${!PENDING_SECRETS[@]}"; do keys+="$k "; done; keys="${keys% }"
  # Write first: if storing fails (no passphrase, keyring locked), the old credentials are still there
  case "$SECRET_STORE" in
    secret-tool)
      for k in "${!PENDING_SECRETS[@]}"; do
        printf '%s' "${PENDING_SECRETS[$k]}" | b64enc | secret-tool store --label="$SECRET_SERVICE: $NAME $k" \
          service "$SECRET_SERVICE" instance "$NAME" key "$k" || die "Could not save $k to the keyring"
      done ;;
    keychain)
      for k in "${!PENDING_SECRETS[@]}"; do
        # value via stdin-fed `security -i` so it never appears in the process list
        printf 'add-generic-password -U -s "%s" -a "%s/%s" -w "%s"\n' "$SECRET_SERVICE" "$NAME" "$k" \
          "$(printf '%s' "${PENDING_SECRETS[$k]}" | b64enc)" | security -i >/dev/null || die "Could not save $k to the Keychain"
      done ;;
    passphrase|plain|dpapi)
      for k in "${!PENDING_SECRETS[@]}"; do printf '%s=%s\n' "$k" "$(printf '%s' "${PENDING_SECRETS[$k]}" | b64enc)"; done \
        | file_lines_write "$SECRET_STORE" || exit 1 ;;
    *) die "Unknown secret store '$SECRET_STORE'" ;;
  esac
  secrets_delete "$SECRET_STORE" "$keys"
  for k in "${!PENDING_SECRETS[@]}"; do SECRET_CACHE["$k"]="${PENDING_SECRETS[$k]}"; done
  SECRET_KEYS="$keys"; SECRET_CACHE_FOR="$NAME"
  PENDING_SECRETS=()
}

secrets_load() { # fills SECRET_CACHE for $NAME (asks for the passphrase at most once)
  [ "$SECRET_CACHE_FOR" = "$NAME" ] && return 0
  SECRET_CACHE=(); local k v l
  case "$SECRET_STORE" in
    secret-tool)
      for k in $SECRET_KEYS; do
        v="$(secret-tool lookup service "$SECRET_SERVICE" instance "$NAME" key "$k")" || die "Secret $k of '$NAME' is missing from the keyring. Re-enter it with: sand setup -n $NAME"
        SECRET_CACHE["$k"]="$(b64dec <<<"$v")"
      done ;;
    keychain)
      for k in $SECRET_KEYS; do
        v="$(security find-generic-password -s "$SECRET_SERVICE" -a "$NAME/$k" -w 2>/dev/null)" || die "Secret $k of '$NAME' is missing from the Keychain. Re-enter it with: sand setup -n $NAME"
        SECRET_CACHE["$k"]="$(b64dec <<<"$v")"
      done ;;
    passphrase|plain|dpapi)
      local lines; lines="$(file_lines_read "$SECRET_STORE")" || exit 1   # a failed unlock must stop here
      while IFS= read -r l; do k="${l%%=*}" v="${l#*=}"; [ -n "$l" ] && SECRET_CACHE["$k"]="$(b64dec <<<"$v")"; done <<<"$lines" ;;
    "") ;;
    *) die "Unknown secret store '$SECRET_STORE'" ;;
  esac
  SECRET_CACHE_FOR="$NAME"
}

secret_get() { secrets_load; printf '%s' "${SECRET_CACHE[$1]:-}"; }

secrets_delete() { # [keep_store [keep_keys]]: removes $NAME's stored secrets from every backend
  # (so switching backends leaves nothing behind), except keep_keys in keep_store, just written there
  local keep="${1:-}" keep_keys=" ${2:-} " k b
  if command -v secret-tool >/dev/null && [ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    for k in $SECRET_KEYS; do
      [ "$keep" = secret-tool ] && [[ "$keep_keys" == *" $k "* ]] && continue
      secret-tool clear service "$SECRET_SERVICE" instance "$NAME" key "$k" 2>/dev/null || true
    done
  fi
  if is_macos && command -v security >/dev/null; then
    for k in $SECRET_KEYS; do
      [ "$keep" = keychain ] && [[ "$keep_keys" == *" $k "* ]] && continue
      security delete-generic-password -s "$SECRET_SERVICE" -a "$NAME/$k" >/dev/null 2>&1 || true
    done
  fi
  for b in passphrase plain dpapi; do [ "$b" = "$keep" ] || rm -f "$(secret_file "$b")"; done
  SECRET_CACHE=(); SECRET_CACHE_FOR=""
}

# ───────────────────────────── runtime files for the VPN gateway ─────────────────────────────
runtime_dir() { # private, memory-backed where possible; cleared at logout/reboot
  if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ]; then echo "$XDG_RUNTIME_DIR/sand/$NAME"
  else echo "${TMPDIR:-/tmp}/sand-$(id -u)/$NAME"; fi
}

selinux_opt() { if [ -e /sys/fs/selinux/enforce ]; then echo ",z"; fi; }

runtime_secrets_write() { # writes the gateway's secret files (gluetun reads /run/secrets/<name>)
  local d k f; d="$(runtime_dir)"
  ( umask 077; mkdir -p "$d" )
  chmod 700 "$(dirname "$d")" "$d"
  secrets_load
  for k in $SECRET_KEYS; do
    case "$k" in
      WIREGUARD_PRIVATE_KEY) f=wireguard_private_key ;; WIREGUARD_PRESHARED_KEY) f=wireguard_preshared_key ;;
      OPENVPN_USER) f=openvpn_user ;; OPENVPN_PASSWORD) f=openvpn_password ;; WG_CONF) f=wg0.conf ;; *) continue ;;
    esac
    ( umask 077; printf '%s' "${SECRET_CACHE[$k]}" >"$d/$f" )
  done
}

runtime_secrets_clear() { # gluetun has read them by now; nothing stays behind on disk
  local d; d="$(runtime_dir)"
  [ -d "$d" ] && find "$d" -type f -exec sh -c 'for f; do : >"$f"; rm -f "$f"; done' sh {} + 2>/dev/null
  return 0
}

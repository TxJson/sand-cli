# Base images: curated distro list, family detection, Docker Hub tags, building sand images.
# shellcheck shell=bash

# ───────────────────────────── naming ─────────────────────────────
image_slug() { # image ref -> tag-safe slug ("ghcr.io/me/dev:1.2" -> "ghcr.io-me-dev-1.2")
  local s="${1,,}"; s="${s//[^a-z0-9_.-]/-}"; echo "${s:0:120}"
}
std_iname() { echo "sand:$(image_slug "$BASE_IMAGE")"; }
iname() { echo "${IMAGE:-$(std_iname)}"; }   # IMAGE is set when restored from an exported snapshot

image_repo() { local r="${1%@*}"; [[ "${r##*/}" == *:* ]] && r="${r%:*}"; echo "$r"; }
image_tag()  { local r="${1%@*}"; if [[ "${r##*/}" == *:* ]]; then echo "${r##*:}"; else echo latest; fi; }

# ───────────────────────────── curated distros (image/distros.conf) ─────────────────────────────
distro_rows() { grep -v '^[[:space:]]*\(#\|$\)' "$DISTROS_FILE" | sed 's/[[:space:]]*|[[:space:]]*/|/g; s/^[[:space:]]*//; s/[[:space:]]*$//'; }
distro_field() { # id field# (1 id, 2 label, 3 repo, 4 versions, 5 family)
  distro_rows | awk -F'|' -v id="$1" -v f="$2" '$1==id {print $f}'
}
distro_for_repo() { distro_rows | awk -F'|' -v r="$1" '$3==r {print $1; exit}'; }

# ───────────────────────────── family detection ─────────────────────────────
family_from_os_release() { # stdin: /etc/os-release -> family name, or "byo" when unknown
  local rel id like w
  rel="$(cat)"
  id="$(sed -n 's/^ID=//p' <<<"$rel" | tr -d '"'\'' ')"
  like="$(sed -n 's/^ID_LIKE=//p' <<<"$rel" | tr -d '"'\''')"
  # your own family for this exact distro wins (~/.config/sand/families/<ID>.sh)
  [ -n "$id" ] && [ -f "$USER_FAMILIES_DIR/$id.sh" ] && { echo "$id"; return; }
  for w in $id $like; do
    case "$w" in
      debian|ubuntu) echo apt; return ;;
      fedora|rhel|centos) echo dnf; return ;;
      arch|archlinux) echo pacman; return ;;
      alpine) echo apk; return ;;
    esac
  done
  echo byo
}

os_release_of() { # image -> its /etc/os-release (empty if it has none)
  docker run --rm --network none --entrypoint cat "$1" /etc/os-release /usr/lib/os-release 2>/dev/null | head -40 || true
}

pretty_name_of() { sed -n 's/^PRETTY_NAME=//p' | tr -d '"' | head -1; }

pull_base() { # image -> pulls it, with a clear message when it doesn't exist for this CPU
  local out
  docker image inspect "$1" >/dev/null 2>&1 || info "Downloading $1…"
  if ! out="$(docker pull -q "$1" 2>&1)"; then
    if grep -qi 'no matching manifest' <<<"$out"; then
      die "$1 has no build for this computer's CPU ($(uname -m)). Pick another version or image."
    fi
    die "Could not pull $1: $(tail -1 <<<"$out")"
  fi
}

# ───────────────────────────── Docker Hub tags ─────────────────────────────
hub_tags() { # repo -> up to 5 newest version-like tags (Docker Hub only)
  local repo="$1" ns
  [[ "${repo%%/*}" == *.* || "${repo%%/*}" == *:* ]] && return 1   # another registry
  ns="$repo"; [[ "$repo" == */* ]] || ns="library/$repo"
  curl -fsS --max-time 10 "https://hub.docker.com/v2/repositories/$ns/tags?page_size=100&ordering=last_updated" 2>/dev/null \
    | grep -o '"name":"[^"]*"' | cut -d'"' -f4 \
    | grep -E '^v?[0-9]{1,4}(\.[0-9]{1,3}){0,2}$' | sort -Vru | head -5
}

# ───────────────────────────── building ─────────────────────────────
build_image() { # [--fresh]
  local extra=() ctx
  [ "${1:-}" = --fresh ] && extra=(--pull --no-cache)
  if [ -d "$USER_FAMILIES_DIR" ]; then ctx="$USER_FAMILIES_DIR"; else ctx="$(mktemp -d)"; TMP_DIRS+=("$ctx"); fi
  # The build runs on Docker's own network, so its scripts can't reach services on this computer
  # or the LAN. A VPN app on the host (e.g. Mullvad) can block that network: then
  # SAND_BUILD_HOST_NETWORK=1 builds with the host's network instead.
  [ "${SAND_BUILD_HOST_NETWORK:-}" = 1 ] && extra+=(--network host)
  info "Building image $(std_iname) from $BASE_IMAGE ($FAMILY): a few minutes"
  run_build "${extra[@]}" -t "$(std_iname)" \
    --build-arg BASE_IMAGE="$BASE_IMAGE" --build-arg FAMILY="$FAMILY" \
    --build-context families="$ctx" \
    --label sand.base="$BASE_IMAGE" --label sand.family="$FAMILY" \
    -f "$ROOT/image/Dockerfile" "$ROOT/image" \
    || die "Building the image failed${BUILD_LOG:+ (full output: $BUILD_LOG)}. If downloads timed out, check that Docker containers can reach the internet (a VPN app on this computer can block them: then try SAND_BUILD_HOST_NETWORK=1)."
}

# docker build without the flood: the whole output goes to a log in the settings folder, a
# terminal shows the current step on one line, and a failure shows the end of the log.
# SAND_DEBUG=1 streams everything instead.
BUILD_LOG=""
run_build() { # docker build arguments...
  local rc=0
  if [ "${SAND_DEBUG:-}" = 1 ]; then
    docker build "$@"
    return
  fi
  BUILD_LOG="$CONFIG_DIR/logs/build-$(std_iname | tr -c 'A-Za-z0-9._\n-' '-').log"
  mkdir -p "${BUILD_LOG%/*}"
  docker build --progress=plain "$@" 2>&1 | tee "$BUILD_LOG" | build_progress || rc=$?
  if [ $rc != 0 ]; then
    echo "   ... the last lines of $BUILD_LOG:" >&2
    tail -n 30 "$BUILD_LOG" | sed 's/^/   /' >&2
  fi
  return $rc
}

build_progress() { # docker's plain build output on stdin -> one updating step line on a terminal
  local line cols re='^#[0-9]+ (\[[^]]*\] .*)'
  if ! [ -t 2 ]; then
    cat >/dev/null
    return 0
  fi
  cols="${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}"
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] || continue
    printf '\r\e[K   %s' "${BASH_REMATCH[1]:0:cols-4}" >&2
  done
  printf '\r\e[K' >&2
}

ensure_image() {
  docker image inspect "$(iname)" >/dev/null 2>&1 && return
  [ -n "$IMAGE" ] && die "Snapshot image $IMAGE is missing. Re-import the bundle, or run 'sand rebuild -n $NAME' to go back to the standard image."
  build_image
}

# ───────────────────────────── choosing a base image ─────────────────────────────
resolve_family() { # sets FAMILY for BASE_IMAGE (pulls it); asks about bring-your-own mode for unknown distros
  local rel id pretty
  pull_base "$BASE_IMAGE"
  rel="$(os_release_of "$BASE_IMAGE")"
  FAMILY="$(family_from_os_release <<<"$rel")"
  pretty="$(pretty_name_of <<<"$rel")"; id="$(sed -n 's/^ID=//p' <<<"$rel" | tr -d '"')"
  if [ "$FAMILY" = byo ]; then
    warn "${pretty:-$BASE_IMAGE}: no built-in support for this distro${id:+ (ID=$id)}."
    echo "   Bring-your-own mode installs nothing: the image must already have bash, sudo, curl, git, iptables, sshd, useradd…" >&2
    if is_tty && [ "${SETUP_INTERACTIVE:-0}" = 1 ]; then
      ui_select "Use $BASE_IMAGE in bring-your-own mode?" 0 "yes (checked when the image is built)" "no, pick another image"
      [ "$UI_INDEX" = 0 ] || return 1
    fi
  else
    ok "Detected: ${pretty:-$BASE_IMAGE} · $FAMILY family"
  fi
}

pick_base_image() { # interactive: sets BASE_IMAGE and FAMILY
  local -a ids labels; local row i def=0 cur_distro
  cur_distro="$(distro_for_repo "$(image_repo "$BASE_IMAGE")")"
  while IFS='|' read -r -a row; do
    ids+=("${row[0]}"); labels+=("${row[1]}")
    [ "${row[0]}" = "$cur_distro" ] && def=$((${#ids[@]} - 1))
  done < <(distro_rows)
  ids+=(other); labels+=("Other image…  (any image Docker can pull, e.g. ghcr.io/me/dev:1.0)")
  [ -n "$cur_distro" ] || [ "$CONFIGURED" = 0 ] || def=$((${#ids[@]} - 1))

  while true; do
    ui_select "Operating system" "$def" "${labels[@]}"
    local id="${ids[$UI_INDEX]}"
    if [ "$id" = other ]; then
      ui_input "Image (name:tag)" "$([ -z "$cur_distro" ] && echo "$BASE_IMAGE")"
      [ -n "$UI_VALUE" ] || continue
      BASE_IMAGE="$UI_VALUE"
    else
      pick_version "$id" || continue
    fi
    resolve_family && return 0
  done
}

pick_version() { # distro id -> sets BASE_IMAGE (returns 1 to go back)
  local repo label cur_tag d=0 i
  repo="$(distro_field "$1" 3)"; label="$(distro_field "$1" 2)"
  local -a vers; read -r -a vers <<<"$(distro_field "$1" 4)"
  [ "$(image_repo "$BASE_IMAGE")" = "$repo" ] && cur_tag="$(image_tag "$BASE_IMAGE")"
  for i in "${!vers[@]}"; do [ "${vers[i]}" = "${cur_tag:-}" ] && d=$i; done
  local -a opts=("${vers[@]}")
  opts[0]="${vers[0]}  (recommended)"
  opts+=("Search Docker Hub…  (newest 5 versions)" "Type a version…" "← back")
  ui_select "$label version" "$d" "${opts[@]}"
  local n=${#vers[@]}
  case "$UI_INDEX" in
    "$n")
      local -a found; mapfile -t found < <(hub_tags "$repo")
      if [ ${#found[@]} -eq 0 ]; then warn "Could not get versions from Docker Hub (offline or rate-limited)"; return 1; fi
      ui_select "$label versions on Docker Hub (newest first)" 0 "${found[@]}"
      BASE_IMAGE="$repo:${found[$UI_INDEX]}" ;;
    "$((n + 1))")
      ui_input "$label version (Docker tag)" "${cur_tag:-}"
      [ -n "$UI_VALUE" ] || return 1
      BASE_IMAGE="$repo:$UI_VALUE" ;;
    "$((n + 2))") return 1 ;;
    *) BASE_IMAGE="$repo:${vers[$UI_INDEX]}" ;;
  esac
}

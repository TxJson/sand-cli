# Copying existing logins/configs from this machine into a container.
# shellcheck shell=bash

# name | label | paths relative to $HOME
PROFILES=(
  "claude|Claude Code|.claude .claude.json"
  "codex|Codex|.codex"
  "gemini|Gemini CLI|.gemini"
  "opencode|opencode|.config/opencode .local/share/opencode"
  "aider|Aider|.aider.conf.yml"
  "copilot|GitHub Copilot CLI|.copilot"
  "cursor|Cursor Agent|.cursor/cli-config.json .config/cursor"
  "amp|Amp|.config/amp .local/share/amp"
  "gh|GitHub CLI login|.config/gh"
  "git|Git config|.gitconfig"
)

profile_paths_present() { # "a b" -> present ones
  local p; for p in $1; do [ -e "$HOME/$p" ] && echo "$p"; done; return 0
}

sum_cmd() { if command -v sha256sum >/dev/null; then echo sha256sum; else echo "shasum -a 256"; fi; }

host_file_sums() { # paths under ~ -> "sha256  path" for every regular file, sorted
  # shellcheck disable=SC2046 # the command is two words on macOS
  (cd "$HOME" && find "$@" -type f -exec $(sum_cmd) {} +) | LC_ALL=C sort
}

ctr_file_sums() { # paths under the container's ~ -> the same list, from inside the container
  docker exec -u dev "$(cname)" sh -c 'cd /home/dev && find "$@" -type f -exec sha256sum {} +' sh "$@" | LC_ALL=C sort
}

# Copies paths under ~ into the container. Returns non-zero unless the copy worked and every
# file arrived with the same content: setup deletes the originals only after that.
copy_profile() { # paths...
  local p d missing
  local -a st
  tar -C "$HOME" -cf - -- "$@" | docker exec -i -u root "$(cname)" tar -C /home/dev -xf - --no-same-owner
  st=("${PIPESTATUS[@]}")
  if [ "${st[0]}" != 0 ] || [ "${st[1]}" != 0 ]; then
    warn "Copying ~/${*// /, ~/} failed (some files could not be read or written)"
    return 1
  fi
  for p in "$@"; do
    docker exec -u root "$(cname)" chown -R dev:dev "/home/dev/$p"
    d="$(dirname "$p")"
    while [ "$d" != . ]; do docker exec -u root "$(cname)" chown dev:dev "/home/dev/$d"; d="$(dirname "$d")"; done
  done
  missing="$(LC_ALL=C comm -23 <(host_file_sums "$@") <(ctr_file_sums "$@"))"
  if [ -n "$missing" ]; then
    warn "Verification failed for ~/${*// /, ~/}: $(wc -l <<<"$missing" | tr -d ' ') file(s) differ or are missing in the container"
    return 1
  fi
}

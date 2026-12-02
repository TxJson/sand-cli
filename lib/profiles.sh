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

count_entries() { find "$@" \( -type f -o -type d \) 2>/dev/null | wc -l; }

copy_profile() { # paths... ; returns non-zero if verification fails
  local p d
  tar -C "$HOME" -cf - -- "$@" 2>/dev/null | docker exec -i -u root "$(cname)" tar -C /home/dev -xf - --no-same-owner
  for p in "$@"; do
    docker exec -u root "$(cname)" chown -R dev:dev "/home/dev/$p"
    d="$(dirname "$p")"
    while [ "$d" != . ]; do docker exec -u root "$(cname)" chown dev:dev "/home/dev/$d"; d="$(dirname "$d")"; done
    local h c
    h="$(cd "$HOME" && count_entries "$p")"
    c="$(docker exec -u dev "$(cname)" sh -c "cd /home/dev && find '$p' \( -type f -o -type d \) | wc -l")"
    [ "$c" -ge "$h" ] || { warn "Verification failed for ~/$p (host $h entries, container $c)"; return 1; }
  done
}

# Login shells: some distros (e.g. Debian) reset PATH in /etc/profile
case ":$PATH:" in *":$HOME/.local/share/mise/shims:"*) ;; *) PATH="$HOME/.local/bin:$HOME/.local/share/mise/shims:$PATH" ;; esac
export PATH

# shellcheck shell=bash
# Shared by X11 and interactive zsh. Read only the literal desktop section.
load_desktop_environment() {
  local file="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d/90-quickshell.conf"
  local line key value shared=no pattern='^[A-Z][A-Z0-9_]*="[^"$\\]*"$'
  [[ -r "$file" ]] || return 0
  while IFS= read -r line; do
    if [[ "$line" == '# Desktop and interactive shells' ]]; then
      shared=yes
    elif [[ "$shared" == yes && "$line" =~ $pattern ]]; then
      key=${line%%=*}
      value=${line#*=\"}
      export "$key=${value%\"}"
    fi
  done < "$file"
}
load_desktop_environment
unset -f load_desktop_environment

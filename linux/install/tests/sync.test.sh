#!/usr/bin/bash

set -Eeuo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
temporary="$(mktemp -d)"
trap 'rm -rf "$temporary"' EXIT

cp -a "$repo_root/linux" "$temporary/linux"
policy="$temporary/system/polkit-1/rules.d/50-dotfiles-fprint-self.rules"
sed -i "s|/usr/share/polkit-1|$temporary/system/polkit-1|g" "$temporary/linux/install/managed-paths.sh"
printf '%s\n' '#!/usr/bin/bash' 'echo "greeter $1" >> "$DOTPKG_TEST_HELPERS"' > "$temporary/linux/install/greeter"
mkdir -p "$temporary/bin" "$temporary/home" "$temporary/linux/hosts"
printf '%s\n' '#!/usr/bin/bash' '[[ ${!#} == "$DOTFILES/system/"* ]] || exit 1' 'exec "$@"' > "$temporary/bin/sudo"
chmod +x "$temporary/bin/sudo"
mkdir -p "$temporary/home/.config/dotpkg"
ln -s "$temporary/linux/config/quickshell" "$temporary/home/.config/quickshell"
printf '%s\n' '#!/usr/bin/bash' 'echo "$1" >> "$DOTPKG_TEST_HELPERS"' > "$temporary/linux/config/quickshell/scripts/backend"
printf 'local manifest\n' > "$temporary/home/.config/dotpkg/package.yaml"
printf '{}\n' > "$temporary/linux/hosts/laptop.yaml"
printf '%s\n' '#!/usr/bin/bash' 'exit 0' > "$temporary/linux/install/preflight"
printf '%s\n' '#!/usr/bin/bash' 'exit 0' > "$temporary/linux/install/bootstrap-yay"
printf '%s\n' '#!/usr/bin/bash' 'exit 0' > "$temporary/linux/install/openeffects"
printf '%s\n' '#!/usr/bin/bash' 'printf "%s\\n" binaries >> "$DOTPKG_TEST_HELPERS"' > "$temporary/linux/install/binaries"
printf '%s\n' '#!/usr/bin/bash' 'printf "%s\\n" "$@" > "$DOTPKG_TEST_ARGS"' > "$temporary/bin/dotpkg"
chmod +x "$temporary/linux/install/preflight" "$temporary/linux/install/bootstrap-yay" "$temporary/linux/install/binaries" "$temporary/bin/dotpkg"

PATH="$temporary/bin:$PATH" HOME="$temporary/home" DOTFILES="$temporary" \
  XDG_CONFIG_HOME="$temporary/home/.config" XDG_STATE_HOME="$temporary/state" DOTPKG_BIN="$temporary/bin/dotpkg" \
  DOTPKG_YES=1 DOTPKG_TEST_ARGS="$temporary/full-args" DOTPKG_TEST_HELPERS="$temporary/helpers" \
  bash "$temporary/linux/install/sync" --desktop --host laptop --dry-run --replace --restart-services
cat > "$temporary/expected-full" <<EOF
sync
--profile
desktop
--host
$temporary/linux/hosts/laptop.yaml
--dry-run
--yes
--manifest
$temporary/linux/packages.yaml
--state-file
$temporary/home/.config/dotpkg/state.yaml
--resources
--root
$temporary
--replace
--restart-services
EOF
cmp "$temporary/expected-full" "$temporary/full-args"
[ ! -e "$policy" ]
[ ! -e "$temporary/helpers" ]

PATH="$temporary/bin:$PATH" HOME="$temporary/home" DOTFILES="$temporary" \
  XDG_CONFIG_HOME="$temporary/home/.config" XDG_STATE_HOME="$temporary/state" DOTPKG_BIN="$temporary/bin/dotpkg" \
  DOTPKG_TEST_ARGS="$temporary/packages-args" DOTPKG_TEST_HELPERS="$temporary/helpers" \
  bash "$temporary/linux/install/sync" --server --packages-only --dry-run
cat > "$temporary/expected-packages" <<EOF
sync
--profile
server
--dry-run
--manifest
$temporary/linux/packages.yaml
--state-file
$temporary/home/.config/dotpkg/state.yaml
EOF
cmp "$temporary/expected-packages" "$temporary/packages-args"
[ ! -e "$temporary/helpers" ]

PATH="$temporary/bin:$PATH" HOME="$temporary/home" DOTFILES="$temporary" \
  XDG_CONFIG_HOME="$temporary/home/.config" XDG_STATE_HOME="$temporary/state" DOTPKG_BIN="$temporary/bin/dotpkg" \
  DOTPKG_TEST_ARGS="$temporary/refresh-args" DOTPKG_TEST_HELPERS="$temporary/helpers" \
  bash "$temporary/linux/install/sync" --server --packages-only --refresh-manifest
cmp "$temporary/linux/packages.yaml" "$temporary/home/.config/dotpkg/package.yaml"
grep -Fxq "$temporary/linux/packages.yaml" "$temporary/refresh-args"
backup="$(find "$temporary/home/.config/dotpkg" -name 'package.yaml.bak.*' -type f -print -quit)"
cmp <(printf 'local manifest\n') "$backup"
[ ! -e "$policy" ]
[ ! -e "$temporary/helpers" ]

for helper in wifi-owner kmonad-device-manager; do
  printf 'exit 0\n' > "$temporary/linux/install/$helper"
done
printf 'pass\n' > "$temporary/linux/install/opencode-voice-settings.py"
PATH="$temporary/bin:$PATH" HOME="$temporary/home" DOTFILES="$temporary" \
  XDG_CONFIG_HOME="$temporary/home/.config" XDG_STATE_HOME="$temporary/state" DOTPKG_BIN="$temporary/bin/dotpkg" \
  DOTPKG_TEST_ARGS="$temporary/desktop-args" DOTPKG_TEST_HELPERS="$temporary/helpers" \
  bash "$temporary/linux/install/sync" --desktop
cmp <(printf 'binaries\ngreeter --refresh\nbuild\n') "$temporary/helpers"
[ ! -L "$policy" ]
cmp "$temporary/linux/system/50-dotfiles-fprint-self.rules" "$policy"

printf 'sync command: ok\n'

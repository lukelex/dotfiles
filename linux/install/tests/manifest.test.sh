#!/usr/bin/bash

set -Eeuo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

assert_equal() {
  [ "$1" = "$2" ] || { printf 'Expected %s, got %s\n' "$2" "$1" >&2; exit 1; }
}

mapfile -t top_level < <("$repo_root/linux/install/yq" -r 'keys[]' "$repo_root/linux/packages.yaml")
assert_equal "${top_level[*]}" 'source onboarding self_update common profiles resources'
mapfile -t desktop_level < <("$repo_root/linux/install/yq" -r '.profiles.desktop | keys[]' "$repo_root/linux/packages.yaml")
assert_equal "${desktop_level[*]}" 'packages options'
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.i3."bibata-cursor-theme-bin".configs | contains(["icons/x11/Bibata-Modern-Amber:$HOME/.icons/Bibata-Modern-Amber"])' "$repo_root/linux/packages.yaml" >/dev/null
assert_equal "$(readlink "$repo_root/icons/x11/Bibata-Modern-Amber/cursors/up_arrow")" /usr/share/icons/Bibata-Modern-Amber/cursors/center_ptr
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.i3 | has("xorg-xrdb")' "$repo_root/linux/packages.yaml" >/dev/null
(
  HOME=$(mktemp -d)
  DOTFILES="$HOME/dotfiles"
  trap 'rm -rf "$HOME"' EXIT
  mkdir -p "$HOME/dotfiles/linux/config" "$HOME/.config/system-settings"
  cp "$repo_root/linux/variables.env" "$HOME/dotfiles/linux/"
  touch "$HOME/dotfiles/linux/config/"{session-environment.sh,keyboard,autostart}
  printf 'cursor-theme=TestTheme\ncursor-size=32\n' > "$HOME/.config/system-settings/appearance.conf"
  xrdb() { [[ "$1" == -merge ]] && cat > "$HOME/resources"; }
  source "$repo_root/linux/xprofile"
  assert_equal "$(cat "$HOME/resources")" $'Xcursor.theme: TestTheme\nXcursor.size: 32'
)
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.i3."i3-wm".configs | map(select(. == "linux/xinitrc:$HOME/.xinitrc")) | length > 0' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.dotfiles.configs | map(select(. == "linux/xinitrc:$HOME/.xinitrc")) | length == 0' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.hyprland.hyprland.configs | map(select(. == "linux/config/hypr:$XDG_CONFIG_HOME/hypr")) | length > 0' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.hyprland | has("nwg-hello") | not' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.desktop | (has("cage") and has("greetd") and has("quickshell"))' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.hyprland | (has("hypridle") and has("hyprlock"))' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.desktop |
  (has("pam") and has("pambase") and has("fprintd") and has("libx11") and
  has("qt6-base") and has("qt6-wayland") and has("quickshell"))' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.resources.configs[] | select(.source == "linux/config/session/dotfiles-lock.service")' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.hyprland | (has("kanshi") and has("wl-clipboard") and has("xwaylandvideobridge"))' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.desktop | has("sox")' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.desktop | (has("alsa-utils") and has("bzip2") and has("pipewire-alsa"))' "$repo_root/linux/packages.yaml" >/dev/null
grep -Fq '"plugins": ["@juliuskb/opencode-voice@0.0.9"]' "$repo_root/linux/config/opencode/opencode.jsonc"
"$repo_root/linux/install/yq" -e '.resources.remote_bundles[] | select(.name == "grill-me") |
  [(.repository == "mattpocock/skills"), (.target == "$HOME/.local/share/dotpkg/opencode-skills"),
  (.profiles == null), (.selections == null),
  (.paths | contains(["skills/productivity/grill-me", "skills/productivity/grilling", "skills/engineering", "LICENSE"]))] |
  all' "$repo_root/linux/packages.yaml" >/dev/null
grep -Fq '"~/.local/share/dotpkg/opencode-skills"' "$repo_root/linux/config/opencode/opencode.jsonc"
"$repo_root/linux/install/yq" -e '[.onboarding.steps[].id | select(. == "skills")] | length == 0' "$repo_root/linux/packages.yaml" >/dev/null
"$repo_root/linux/install/yq" -e '.profiles.desktop.packages.desktop."opencode-desktop".source == "appimage" and .profiles.desktop.packages.desktop."opencode-desktop".sha256 == "e5e59645631380f545449118c5dbb069a45d4c7a98a996e62b7ce42bfb661eb2"' "$repo_root/linux/packages.yaml" >/dev/null
grep -Fq 'install_link "$DOTFILES/linux/devices/pointers.conf" "/etc/X11/xorg.conf.d/30-pointers.conf"' "$repo_root/linux/install/configs-system"
grep -Fq 'Option "NaturalScrolling" "true"' "$repo_root/linux/devices/pointers.conf"

target=dotfiles-notifications.target
manifest="$repo_root/linux/packages.yaml"
yq="$repo_root/linux/install/yq"
"$yq" -e '.resources.configs[] | select(.source == "linux/config/session/dotfiles-notifications.target") |
  [(.target == "$XDG_CONFIG_HOME/systemd/user/dotfiles-notifications.target"), (.profiles[0] == "desktop"), ((.profiles | length) == 1)] | all' "$manifest" >/dev/null
"$yq" -e '.resources.services[] | select(.name == "dotfiles-notifications.target") |
  [(.scope == "user"), (.profiles[0] == "desktop"), ((.profiles | length) == 1)] | all' "$manifest" >/dev/null
grep -Fxq 'WantedBy=dotfiles-desktop.target' "$repo_root/linux/config/session/$target"
for device in bluetooth usb; do
  unit="$device-notify.service"
  file="$repo_root/linux/config/$device-notify/$unit"
  assert_equal "$(grep '^PartOf=' "$file")" "PartOf=$target"
  assert_equal "$(grep '^WantedBy=' "$file")" "WantedBy=$target"
  grep -Fq "linux/config/$device-notify/$unit:\$XDG_CONFIG_HOME/systemd/user/$unit" "$manifest"
  "$yq" -e ".profiles.desktop.packages.desktop[].services.user[] | select(. == \"$unit\")" "$manifest" >/dev/null
done

printf 'manifest structure: ok\n'

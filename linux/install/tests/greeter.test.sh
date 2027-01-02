#!/usr/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../../.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
env make -s -C linux/config/quickshell/greeter stage DESTDIR="$stage"
dest="$stage/usr/share/dotfiles/greeter"
test -x "$dest/i3-session"
grep -qF 'XCURSOR_THEME=Bibata-Modern-Amber XCURSOR_SIZE=28' "$stage/etc/greetd/config.toml"
grep -qF 'background_color = "0xff111820"' linux/config/hypr/hyprland.lua
grep -qF '/usr/share/dotfiles/greeter/greeter.qml' "$stage/etc/greetd/config.toml"
grep -qF '/usr/share/dotfiles/greeter/i3-session' "$dest/greeter/Sessions.js"
grep -qF 'XKB_DEFAULT_LAYOUT=us XKB_DEFAULT_VARIANT=mac /usr/bin/cage -s -m extend' "$stage/etc/greetd/config.toml"
cmp linux/config/hypr/lock-quotes.txt "$dest/quotes.txt"
cmp linux/config/quickshell/LucideIcon.qml "$dest/LucideIcon.qml"
for icon in battery battery-warning battery-charging network wifi wifi-off; do
  cmp "linux/config/lucide/svg/$icon.svg" "$dest/icons/$icon.svg"
done
for file in greeter.qml greeter/Login.qml greeter/Keyboard.qml StatusProbe.qml DesignTokens.js lock/LockScreen.qml lock/LockBackdrop.qml; do
  cmp "linux/config/quickshell/$file" "$dest/$file"
done
test -z "$(find "$stage" -type l -print -quit)"
test ! -e "$dest/shell.qml"
test ! -e "$dest/sharp.jpg"
mkdir -p "$stage/linux/install" "$stage/linux/config"
mkdir -p "$stage/bin"
for name in i3 i3-with-shmlog startx; do ln -s /bin/true "$stage/bin/$name"; done
sed -i 's/"i3", "debug"/"i3","debug"/' "$dest/greeter/Sessions.js"
ln -s "$PWD/linux/config/quickshell" "$stage/linux/config/quickshell"
sed -e "s|^dest=.*|dest=$dest|" -e "s|^config=.*|config=$stage/etc/greetd/config.toml|" \
  -e "s|^state=/var/lib/dotfiles-greeter|state=$stage/session-state|" \
  -e "s|-x /usr/bin/|-x $stage/bin/|g" \
  -e "s|^pam=.*|pam=$stage/greetd.pam|" \
  -e 's|\$stage\$dest|$stage/usr/share/dotfiles/greeter|g' \
  -e 's|\$stage\$config|$stage/etc/greetd/config.toml|g' \
  -e 's/if (( EUID == 0 )); then/if false; then/' linux/install/greeter > "$stage/linux/install/greeter"
fixture=$stage
# Installer CI has no Qt development headers. Stage the real UI and stand
# in for the two separately compiled native artifacts.
make() {
  local dir=${5#DESTDIR=}
  command make -s -C "$3" stage "DESTDIR=$dir"
  sed -i "s|/usr/share/dotfiles/greeter/greeter.qml|$dest/greeter.qml|" "$dir/etc/greetd/config.toml"
  install -Dm755 /bin/true "$dir/usr/share/dotfiles/greeter/qs-greeter"
  install -Dm755 /bin/true "$dir/usr/share/dotfiles/greeter/dayridge"
  touch "$dir/usr/share/dotfiles/greeter/"{fuji,alpine-lake,bora-bora}{,-blur}.jpg
  install -Dm755 /bin/true "$dir/usr/share/dotfiles/greeter/greeter/native/libkeyboard.so"
}
install -Dm755 /bin/true "$dest/qs-greeter"
install -Dm755 /bin/true "$dest/greeter/native/libkeyboard.so"
sudo() {
  if [[ $* == "install -d -m700 -o greeter $fixture/session-state" ]]; then
    mkdir -m700 "$fixture/session-state"
    return
  fi
  [[ $1 == install && ${!#} == "$dest/"* ]] || exit 1
  echo "$1" >> "$fixture/calls"
  "$@"
}
refresh() ( BASH_ARGV0="$fixture/linux/install/greeter"; source "$fixture/linux/install/greeter" --refresh )
echo public > "$dest/sharp.jpg"
echo stale > "$dest/greeter/Login.qml"
echo unrelated > "$stage/etc/greetd/config.toml"
refresh
test ! -e "$stage/calls"
test ! -d "$stage/session-state"
echo "$dest/greeter.qml" > "$stage/etc/greetd/config.toml"
refresh
echo hyprland > "$stage/session-state/desktop"
refresh
grep -qx hyprland "$stage/session-state/desktop"
cmp linux/config/quickshell/greeter/Login.qml "$dest/greeter/Login.qml"
test -x "$dest/dayridge"
test "$(wc -l < "$stage/calls")" -eq 8
for file in "$dest/"{fuji,alpine-lake,bora-bora}{,-blur}.jpg; do test -f "$file"; done
grep -qx public "$dest/sharp.jpg"
ln -s /bin/true "$stage/bin/start-hyprland"
refresh
grep -Fq '["i3","debug","start-hyprland"]' "$dest/greeter/Sessions.js"
rm "$stage/bin/i3"
refresh
grep -Fq '["start-hyprland"]' "$dest/greeter/Sessions.js"
sudo() {
  case "$1" in
    install|cp|mv|test)
      [[ ${!#} == "$fixture/"* ]] || exit 1
      "$@" ;;
    pacman|systemctl) ;;
    *) exit 1 ;;
  esac
}
id() { echo demo; }
getent() { return 0; }
systemctl() { return 0; }
pacman() {
  for name in system-auth system-login system-local-login; do
    echo "/etc/pam.d/$name [unmodified]"
  done
}
deploy() ( BASH_ARGV0="$fixture/linux/install/greeter"; source "$fixture/linux/install/greeter" "$@" )
stock=linux/config/quickshell/greeter/greetd.pam
cp "$stock" "$stage/greetd.pam"
config="$stage/etc/greetd/config.toml"
echo 'command = "agreety --cmd /bin/sh"' > "$config"
cp "$config" "$stage/before"
deploy --fingerprint
cmp "$stage/before" "$config.original"
grep -qF 'GREETER_USER=demo ' "$stage/etc/greetd/config.toml"
grep -qF 'pam_fprintd.so max-tries=1 timeout=5' "$stage/greetd.pam"
grep -qF 'pam_faillock.so preauth' "$stage/greetd.pam"
grep -qF 'auth       include      system-local-login' "$stage/greetd.pam"
deploy --manual-user --password-only
! grep -q GREETER_USER "$stage/etc/greetd/config.toml"
cmp "$stock" "$stage/greetd.pam"
deploy --settings '{"motion":"reduced","clock":false,"switchLayout":true,"hostname":true}' --manual-user
grep -qF 'XKB_DEFAULT_LAYOUT=us,us XKB_DEFAULT_VARIANT=mac, XKB_DEFAULT_OPTIONS=grp:win_space_toggle ' "$config"
jq -e '.hostname and .switchLayout' "$dest/greeter/widgets.json"
check_ui() ( BASH_ARGV0="$fixture/linux/install/greeter"; source "$fixture/linux/install/greeter" --check-ui )
[[ $(check_ui) == current ]]
echo stale >> "$dest/greeter/Login.qml"
[[ $(check_ui) == pending ]]
! grep -qE 'GREETER_(WALLPAPER|SCENE)=' "$stage/etc/greetd/config.toml"
jq -e '.motion == "reduced" and .clock == false' "$dest/greeter/widgets.json"
if deploy --settings '{"motion":"off","notifications":true}'; then exit 1; fi
refresh
[[ $(check_ui) == current ]]
deploy --settings '{"motion":"reduced","clock":false,"switchLayout":false}' --manual-user
grep -qF 'XKB_DEFAULT_LAYOUT=us XKB_DEFAULT_VARIANT=mac /usr/bin/cage' "$config"
jq -e '.motion == "reduced" and .clock == false' "$dest/greeter/widgets.json"
echo custom > "$stage/greetd.pam"
if deploy --fingerprint; then exit 1; fi
grep -qx custom "$stage/greetd.pam"
# Neither subsequent installs nor refresh may overwrite the rollback copy.
cmp "$stage/before" "$config.original"
cp "$config.original" "$config"
echo rollback > "$dest/greeter/Login.qml"
refresh
cmp "$stage/before" "$config"
grep -qx rollback "$dest/greeter/Login.qml"
echo "Greeter staging passed"

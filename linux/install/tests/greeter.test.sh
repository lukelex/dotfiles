#!/usr/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../../.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
make -s -C linux/config/quickshell/greeter stage DESTDIR="$stage"
dest="$stage/usr/share/dotfiles/greeter"
test -x "$dest/i3-session"
grep -qF '/usr/share/dotfiles/greeter/greeter.qml' "$stage/etc/greetd/config.toml"
grep -qF '/usr/share/dotfiles/greeter/i3-session' "$dest/greeter.qml"
for file in greeter.qml greeter/Login.qml DesignTokens.js lock/LockScreen.qml lock/LockBackdrop.qml; do
  cmp "linux/config/quickshell/$file" "$dest/$file"
done
test -z "$(find "$stage" -type l -print -quit)"
test ! -e "$dest/shell.qml"
test ! -e "$dest/sharp.jpg"
mkdir -p "$stage/linux/install" "$stage/linux/config"
ln -s "$PWD/linux/config/quickshell" "$stage/linux/config/quickshell"
sed -e "s|^dest=.*|dest=$dest|" -e "s|^config=.*|config=$stage/etc/greetd/config.toml|" \
  -e 's|\$stage\$dest|$stage/usr/share/dotfiles/greeter|g' \
  -e 's/if (( EUID == 0 )); then/if false; then/' linux/install/greeter > "$stage/linux/install/greeter"
fixture=$stage
sudo() {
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
echo "$dest/greeter.qml" > "$stage/etc/greetd/config.toml"
refresh
refresh
cmp linux/config/quickshell/greeter/Login.qml "$dest/greeter/Login.qml"
cmp <(echo install) "$stage/calls"
grep -qx public "$dest/sharp.jpg"
echo "Greeter staging passed"

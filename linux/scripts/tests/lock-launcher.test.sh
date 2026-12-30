#!/usr/bin/bash
set -Eeuo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
temporary="$(mktemp -d)"
trap 'rm -rf "$temporary"' EXIT
export HOME="$temporary/home" XDG_RUNTIME_DIR="$temporary/runtime"
export XDG_CACHE_HOME="$temporary/cache" LOCK_ARGUMENTS="$temporary/arguments"
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$temporary/bin"
release="$HOME/dotfiles/linux/config/quickshell/backend/target/release"
mkdir -p "$release"
ln -s "$repo_root/linux/config/hypr" "$HOME/dotfiles/linux/config/hypr"
ln -s "$repo_root/linux/scripts" "$HOME/dotfiles/linux/scripts"
export PATH="$temporary/bin:/usr/bin:/bin"

cat > "$temporary/bin/hyprlock" <<'EOF'
#!/usr/bin/bash
printf '%s\n' "$@" >> "$LOCK_ARGUMENTS"
cp "$2" "$LOCK_ARGUMENTS.config"
EOF
cat > "$temporary/bin/i3lock" <<'EOF'
#!/usr/bin/bash
printf '%s\n' "$@" > "$LOCK_ARGUMENTS"
EOF
cat > "$release/qs-backend" <<'EOF'
#!/usr/bin/bash
if [[ ${HANG_RENDER:-} == 1 ]]; then sleep 60; fi
exit 1
EOF
chmod +x "$release/qs-backend"
for command in fprintd-list magick qs; do
  printf '#!/usr/bin/bash\nexit 1\n' > "$temporary/bin/$command"
done
chmod +x "$temporary/bin/"*

touch "$release/../../../wayland-lock.qml"
cp "$temporary/bin/qs" "$release/qs-lock-pam"
printf '#!/usr/bin/bash\n[[ -n $QS_LOCK_EPOCH && -s $XDG_RUNTIME_DIR/qs-lock-osd/wayland ]] || exit 1\nexit "${MOCK_EXIT:-0}"\n' > "$temporary/bin/qs"
WAYLAND_DISPLAY=fixture MOCK_EXIT=42 "$repo_root/linux/scripts/hyprlock"
test ! -e "$LOCK_ARGUMENTS"
test ! -e "$XDG_RUNTIME_DIR/qs-lock-osd/wayland"
WAYLAND_DISPLAY=fixture MOCK_EXIT=0 "$repo_root/linux/scripts/hyprlock"
grep -F 'hyprlock-minimal.conf' "$LOCK_ARGUMENTS" >/dev/null
rm "$release/qs-lock-pam" "$LOCK_ARGUMENTS" "$LOCK_ARGUMENTS.config"

# A stalled compositor query is bounded as part of the full render budget.
HANG_RENDER=1 timeout -k 1 5 "$repo_root/linux/scripts/hyprlock"
grep -F 'placeholder_text = Password' "$LOCK_ARGUMENTS.config" > /dev/null
grep -Fx -- '--grace' "$LOCK_ARGUMENTS" > /dev/null

# Rendering errors also use a standalone config with no external resources.
rm "$release/qs-backend"
timeout -k 1 5 "$repo_root/linux/scripts/hyprlock"
grep -F 'placeholder_text = Password' "$LOCK_ARGUMENTS.config" > /dev/null

# X11 image generation cannot hold the actual locker behind a stuck xrandr.
touch "$HOME/wallpaper.png"
printf '#!/usr/bin/bash\nsleep 60\n' > "$temporary/bin/xrandr"
chmod +x "$temporary/bin/xrandr"
timeout -k 1 5 "$repo_root/linux/scripts/blurlock"
grep -Fx -- '--color' "$LOCK_ARGUMENTS" > /dev/null
grep -Fx -- '--nofork' "$LOCK_ARGUMENTS" > /dev/null
if grep -Fxq -- '--custom-key-commands' "$LOCK_ARGUMENTS"; then exit 1; fi

printf '# custom-key-commands\n' >> "$temporary/bin/i3lock"
timeout -k 1 5 "$repo_root/linux/scripts/blurlock"
diff -u - <(tail -n 11 "$LOCK_ARGUMENTS") <<'EOF'
--custom-key-commands
--cmd-volume-up
u_audio vol inc &
--cmd-volume-down
u_audio vol dec &
--cmd-audio-mute
u_audio vol toggle &
--cmd-brightness-up
u_backlight inc &
--cmd-brightness-down
u_backlight dec &
EOF
mkdir -p "$HOME/.local/opt/xsecurelock/bin" "$HOME/dotfiles/linux/config/quickshell/lock/x11"
cp "$repo_root/linux/config/quickshell/lock/x11/launch" "$HOME/dotfiles/linux/config/quickshell/lock/x11/"
cat > "$HOME/.local/opt/xsecurelock/bin/xsecurelock" <<'EOF'
#!/usr/bin/bash
set -eu
[[ $XSECURELOCK_PAM_SERVICE == system-local-login ]]
[[ $XSECURELOCK_DISCARD_FIRST_KEYPRESS == 0 ]]
[[ $XSECURELOCK_KEY_XF86MonBrightnessUp_COMMAND == '/usr/local/bin/u_backlight inc' ]]
printf 'xsecurelock\n' > "$LOCK_ARGUMENTS"
EOF
chmod +x "$HOME/.local/opt/xsecurelock/bin/xsecurelock"
# Never launch an installed locker from a unit test.
if [[ ! -x /usr/bin/xsecurelock ]]; then
  "$repo_root/linux/scripts/blurlock"
  grep -Fx xsecurelock "$LOCK_ARGUMENTS" >/dev/null
fi
printf 'lock launcher: ok\n'

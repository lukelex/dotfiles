# Fuzzel themes

- **Super+D** opens the Quickshell application picker. If unavailable, Hyprland
  falls back to Fuzzel and i3 to Rofi.
- **Super+Ctrl+D** opens the Fuzzel theme chooser, then previews your selection in Fuzzel.
- **Super+Ctrl+C** opens Quickshell's `clip:` history. If unavailable, Hyprland
  falls back to Fuzzel and i3 to Rofi.

Slate is the default. Graphite is compact and text-only; Porcelain uses the
Quickshell light palette. Selection is stored in `$XDG_STATE_HOME/fuzzel/theme`
(normally `~/.local/state/fuzzel/theme`). Canceling the chooser preserves it.
Run `u_fuzzel --theme` to choose from a terminal.

`common.ini` contains shared behavior; `themes/*.ini` hold the visual variants.
Direct `fuzzel` invocations use Slate; use `u_fuzzel` for the remembered theme.
App-launch frequency is shared between themes through Fuzzel's standard cache.
Quickshell keeps its own launch counts and follows the shell's theme.

The desktop manifest links this config directory to `~/.config/fuzzel`, and
`linux/install/binaries` installs the `u_fuzzel` helper.

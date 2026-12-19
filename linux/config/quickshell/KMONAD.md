# Keyboard remapping

Open **System Settings → Keyboard & pointer → Keyboard remapping**. KMonad
Device Manager owns keyboard discovery, mapping state and process supervision.
Quickshell displays those observations. KeyboarDeer edits mappings.

- Expand a keyboard to inspect its system name, identity and connection.
  Enter a nickname and choose **Save name**, or clear it and choose **Reset name**.
  Names are local to this computer, keyed by the manager's device ID in
  `$XDG_STATE_HOME/dotfiles/kmonad.conf` (default `~/.local/state/dotfiles/kmonad.conf`).
  For location-based identities, moving a keyboard to a different port can
  change which name it receives. A nickname never changes a mapping.
- **Identify** waits up to 15 seconds for a keypress and temporarily pauses
  remapping on that keyboard. Cancel or leave the page to end identification.
- Only managed mappings have an enable switch. External `.kbd` files are
  read-only here. Disconnected keyboards collapse unless they need attention.
- **Diagnostics → Run diagnostics → Copy diagnostics** copies the original
  check summaries and suggested fixes, including passing checks. These can
  contain device paths and configuration names.

## Runtime behavior

`KmonadService.qml` keeps one event subscription for the shell, including
while Settings is closed. It refreshes the authoritative snapshot on events
and resumes from the snapshot's server ID and cursor after reconnecting.
The first snapshot establishes a baseline. New mapping failures produce a
normal-priority **KMonad** desktop notification. Retries and reconnects do
not repeat it. A healthy, disabled or removed mapping clears its alert state.
Use the existing notification controls to mute KMonad.

An unavailable manager triggers automatic retries. Starting or restarting the
user service requires an explicit action. Missing executables pause retries;
after installing them, use **Check again**. Diagnostics run only on request.

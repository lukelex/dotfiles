# Lock screen and login

Use **Settings → Lock screen → Fullscreen preview** to try different
layouts, idle states and authentication feedback with sample data. The
desktop remains unlocked. Press Escape to leave the preview.

## What owns the lock?

`dotfiles-idle.service` runs the session's idle manager. Explicit locking
and lock-before-sleep both start `dotfiles-lock.service`, independently of
the bar. Its [Rust supervisor](../backend/src/lock.rs) checks the graphical
session and waits for readiness before acknowledging the systemd start job.
Explicit suspend and hibernate stop if this check fails. For lid-close and
other system sleep requests, logind limits how long an inhibitor can delay sleep.

| Session | Readiness and authentication |
| --- | --- |
| i3/X11 | XSecureLock closes its readiness pipe after grabbing input. The supervisor also checks that it stayed alive. `auth_qs` handles password input and the scanner; `saver_qs` draws the UI. The native XSecureLock prompt is the fallback if the Qt host cannot start. |
| Hyprland | `wayland-lock.qml` requests a compositor session lock. The supervisor checks the matching hypridle instance's lock notification through `GetActive`. An unexpected Quickshell exit invokes the minimal Hyprlock configuration with zero grace. |

The two Quickshell hosts share `LockScreen.qml` and `LockBackdrop.qml`.
The login screen uses the same presentation in Cage, with greetd managing
authentication and session launch. The public greeter has separate settings
and remembers only the last successfully launched desktop family.

## Settings and privacy

Lock appearance changes apply on the next lock. **Authentication → Unlock on**
selects the prompt display. The prompt stays on that display while typing
unless the output disappears. **Show personal details** defaults to built-in
panels only. Use **Never** on a mirrored or shared display: hardware mirroring
can show the same pixels on both panels. Notification privacy can further
restrict previews. Camera and microphone indicators follow their own settings.

After 15 seconds secondary information fades. After a minute the clock dims.
Optional **Clock and hints → OLED protection** turns the backdrop black and
shifts the clock and active capture indicators on the existing minute tick.
Display power and lock delays live under **Lock & idle**.

## Keyboard controls and accessibility

On either Quickshell locker, type your password first. Then choose:

| Keys | Action |
| --- | --- |
| Enter | Unlock |
| Ctrl+R, then Enter | Confirm restart |
| Ctrl+P, then Enter | Confirm shutdown |
| Esc | Clear the password and cancel a pending choice |

Restart and shutdown can discard unsaved work. The confirmation expires
after 15 seconds. Only a successful password and account check can send a
power request. Fingerprint unlock cannot authorize one. The session stays
locked while systemd handles the request, including if it refuses the action.
These shortcuts do not apply to the public login screen or fallback lockers.

Under **Settings → Lock screen → Accessibility**, enable **High contrast**
for a black backdrop and a stronger field outline, or **Large password prompt**
for larger controls and hints. Both are off by default. Use the typing state
in the fullscreen preview to check the size without entering a real password.

## Recovery

- **Reader disconnected:** type your password. The Quickshell lockers allow
  up to four retries for scanner unavailability. A rejected account check
  does not trigger recovery. On X11 a sleep notification clears partial
  password input and releases the reader; enter a fresh password after resume.
- **Lock fails or explicit sleep is refused:** stay at the machine and save
  work. Inspect `systemctl --user status dotfiles-idle dotfiles-lock` and
  `journalctl --user -b -u dotfiles-idle -u dotfiles-lock`. X11 reader
  events are available with `journalctl -b -t dotfiles-fingerprint`.
  Avoid stopping the active locker or bypassing lock-before-sleep.
- **Missing or outdated helpers:** from an unlocked desktop run
  `linux/config/quickshell/scripts/backend build` at the repository root.
  This rebuilds the native helpers and embedded X11 UI. Test the next lock
  before relying on automatic sleep.
- **Login unavailable:** see [greeter installation and TTY recovery](../../../../README.md#quickshell-login-for-arch-i3-and-hyprland).
  `linux/install/greeter --check-ui` compares UI sources and the i3 launcher
  against installed files. `--refresh` rebuilds and updates the installed
  files while preserving greetd configuration, PAM and the public wallpaper.

## Validate without locking the desktop

From the repository root, as a normal user:

```sh
linux/config/quickshell/tests/validate-lock
```

The full run needs the desktop build dependencies, Rust, Qt 6 development
and test tools, Node, Python, Bubblewrap, PAM, XSecureLock, Xvfb, xdotool,
i3, picom, Sway, wtype, Cage, Quickshell, ImageMagick, jq and socat.
It rebuilds the local helpers, runs unit and launcher tests, stages a temporary
greeter, then uses virtual displays, a private PAM identity and simulated
reader and sleep events. It does not install the greeter, request real sleep
or launch a user session. `--visual` runs just the offscreen Qt suites used
in CI.

The benchmarks use 1280×720 software rendering. Five seconds of idle CPU
must stay within 5% of one core, with proportional memory below 96 MiB for
the X11 locker tree or 160 MiB for the Wayland shell. The Wayland wake test
includes 200 ms for virtual keyboard setup. These checks cannot measure
physical panel wake-up, real reader behavior or a full boot.

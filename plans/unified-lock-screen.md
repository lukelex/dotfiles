# Unified lock screen for i3 and Hyprland

Replace i3lock-color and Hyprlock with the same Qt Quick scene, authentication
experience, settings and widgets. Keep session locking independent of the bar.
X11 uses XSecureLock with Qt Quick. Hyprland uses the same scene through
`wayland-lock.qml` after the desktop backend build. Keep Hyprlock installed.

### Wayland operation

Run `./linux/install/sync --desktop` with the Hyprland selection. The normal
resource pass links Quickshell and the on-demand lock unit, installs `u_exit`,
and runs `scripts/backend build`. That build installs and checks the PAM
helper and private policy under `backend/target/release`. No extra service
enablement or system PAM edits are needed. Package-only sync skips this step.

`linux/scripts/hyprlock` keeps the existing supervisor entry point and
hypridle readiness check. Quickshell runs separately from the bar, with
file reload disabled. `WlSessionLock` creates a surface per output and
shares one input buffer, PAM pair and set of widget subscriptions. Only
a successful PAM exit with a secure lock starts dismissal. The helper
checks the current UID's username and account policy for both methods.
Password input goes over stdin and supports one hidden PAM prompt. An
unanswered entry clears after 15 seconds. No system PAM files are installed.

Missing builds use Hyprlock. An unexpected exit or failure to acquire the
lock in 3.5 seconds launches minimal Hyprlock. Recovery after a compositor
has orphaned a secure lock depends on that compositor. To force rollback:
`systemctl --user set-environment QS_WAYLAND_LOCK=hyprlock`. Undo with
`systemctl --user unset-environment QS_WAYLAND_LOCK`.

Run `linux/config/quickshell/lock/test-wayland` after building, with Sway,
wtype, Bubblewrap and OpenSSL. This uses a private compositor, disposable
password and PAM policy. It checks rejection, retry, Escape, output addition,
scanner account denial and simulated fingerprint success. Physical Hyprland
readiness, crash recovery, reader hardware and suspend remain to be tested.

Nested Hyprland 0.57.2 under Niri and Weston, launched by start-hyprland
with a disposable PAM identity, reported Hypridle GetActive false before
locking, true while locked and after rejection, then false after success.
The release backend switched `dpmsStatus` off and on with the lock still
active and then logged out cleanly after unlock. The Lua compositor rejected
the old `dispatch dpms off` syntax. This exercise used virtual outputs and
a private bus, so physical panel wake and logind sleep remain unverified.
Killing Quickshell left the compositor locked. The default policy refused
Hyprlock's replacement surface. Setting `misc.allow_session_lock_restore`
to true in the test compositor allowed Hyprlock to take over and verify
the password. This permits other clients to claim an abandoned lock too,
so the desktop keeps the stricter default. A crash after acquisition may
require ending the session from another VT, losing unsaved work.

The [Arch guest run](lock-screen-greeter.md#hyprland-guest-2026-12-30)
also exercised real greetd login, password and account denial, unlock and
logout. See the [Wayland scene](../screenshots/unified-lock/wayland.png)
and [volume overlay](../screenshots/unified-lock/wayland-osd.png) from Sway.

On 2026-12-30, disabling FileView preloading for the two change watches
reduced settled Quickshell PSS from 126,303 to 106,249 KiB in one paired
Sway run. Startup used 36 and 34 ticks respectively, idle used zero ticks
in five seconds, and both runs received all 15 alert changes. A separate
16 MiB file probe confirmed replacement events without a content load.
X11 measured 61,541 KiB settled, three ticks over five seconds and 115
ticks per crossfade at 100 Hz. These samples use different process scopes
and virtual displays; they cannot establish battery life or hardware latency.

`--bench` measures Quickshell plus completed child commands in CPU ticks
and Quickshell alone in KiB PSS. `BENCH_VIEW` optionally selects another
host file. In two paired software-rendered runs, 15 notification replacements
led to 15 lightweight alert reads each time. The full-snapshot version
coalesced updates and completed only 5–10 total widget reads including
startup. Timings varied too much to claim an overall CPU reduction. The new
host used zero measured CPU ticks in both five-second idle intervals.

### X11 daylight backgrounds

The saver and prompt watch `~/wallpaper.png` for atomic replacements. The
desktop schedules real-time updates. `qs-wallpaper lock-frame` prepares a
cached blur and contrast estimate after the grab. The sharp landscape fades
to blur during password entry. Changes between landscapes take 3.5 seconds.
If a frame fails, the view keeps its previous image or the opaque fallback.

System Settings → Lock screen offers an optional six-minute day in Daylight
mode. After a minute on AC, the worker advances an hour every 15 seconds
using a separate `dotfiles/lock/showcase.png` cache. The clock stays live.
Run `linux/config/quickshell/lock/x11/test --wallpaper` for replacement
coverage. Captures: `screenshots/unified-lock/daylight-{idle,typing}.png`.

## 0. Prove the X11 path first

### Run the X11 work in progress (2026-12-28)

From the repository root:

```sh
linux/config/quickshell/scripts/lock-preview
```

This opens an ordinary Qt window. Type any
dummy character for masked feedback, F2 to simulate rejection, Return to
preview the unlock fade, or Escape to hide the prompt and again to close.
Backspace removes a dot and Ctrl+U clears the field. The visible dot count
reveals password length up to 16 Unicode code points. Do not enter a real
password. The preview cannot lock or unlock.

For the isolated end-to-end test, use Arch's `xsecurelock`, `xorg-server-xvfb`,
`xorg-xauth`, `xdotool`, `bubblewrap`, i3, Picom, ImageMagick, OpenSSL,
Qt 6 Quick development tools and the existing Rust backend build dependencies:

```sh
linux/config/quickshell/lock/x11/test
linux/config/quickshell/lock/x11/test --fingerprint
linux/config/quickshell/lock/x11/test --blank
linux/config/quickshell/lock/x11/test --resize
linux/config/quickshell/lock/x11/test --no-reader
linux/config/quickshell/lock/x11/test --denied
```

Build with `linux/config/quickshell/scripts/backend build` after source changes.
The test runs the release helpers via `blurlock`, uses a private passwd file and `pam_unix`
configuration inside Bubblewrap, and drives only a new Xvfb display. It
requires unprivileged namespaces and overlay support. Set `CAPTURE_DIR` to
an existing absolute directory to keep `saver.png`, `auth.png` and `retry.png`.
The `typing.png` and `retry.png` captures show masked input and the inline
error. The test uses the repo's Picom configuration and verifies that the
prompt process survives three wrong passwords before successful unlock.

**Passed:** readiness, distinct saver and prompt, Escape cancellation,
auth renderer termination, independent grab checks, incorrect password,
retry and successful authentication via XSecureLock's `authproto_pam`.
The screenshots below show this version. The Rust helper handles one hidden
password prompt, with a 15-second input timeout. The Qt process receives
presentation states only. The clock and date are live.

**Deployment:** `linux/packages.yaml` selects XSecureLock. The launcher prefers
`/usr/bin/xsecurelock`, then `~/.local/opt/xsecurelock/bin/xsecurelock`.
If neither exists, `blurlock` retains the old i3lock path on machines that
still have it installed. Missing Qt helpers select XSecureLock's built-in
modules. If the Qt prompt cannot start, the auth helper runs `auth_x11`.
Start typing to show the prompt. The first character counts, including Space.
To revert before the next lock on a machine with i3lock still installed,
remove execute permission from `linux/config/quickshell/lock/x11/launch`.

**Fingerprint:** The post-grab callback sends SIGUSR2 to XSecureLock. A separate
PAM process checks the current UID's fingerprint and account policy while
the password conversation stays available. Scanner feedback never authorizes
access. Tests mount a simulated reader inside Bubblewrap only. The physical
reader unlocked with a real finger. The user also tested physical suspend and resume.

**Remaining validation:** The test uses a disposable identity, one virtual output and software rendering. Real
PAM policy variations, multiple prompts, bounded PAM stalls and external monitors
remain open. Never point the fixture PAM stack at a live session.

### Initial feasibility experiment (2026-12-27)

Rendering and input feasibility passed.
Tested XSecureLock 1.9.0 and Qt 6.12.1 on an isolated 1280×720 Xvfb display
with i3 and Picom (XRender). No live locker or installed configuration changed.

| Saver | Authentication prompt |
| --- | --- |
| ![Idle scene](../screenshots/unified-lock/saver.png) | ![Prompt](../screenshots/unified-lock/auth.png) |

The first prototype used a fixed clock and date. A small Qt host loaded the same QML scene in
both helpers using `QWindow::fromWinId($XSCREENSAVER_WINDOW)` and a child
`QQuickView` with software rendering. Use an absolute `XSECURELOCK_AUTH` path:
the relative name fell back to stock authentication. Explicitly show the
foreign auth parent; showing only the child left the saver visible.

- XSecureLock ran its post-lock readiness command. A synthetic key reached
  the auth helper's stdin. The helper could never authorize an unlock.
- An independent Xlib client observed `AlreadyGrabbed` for keyboard and
  pointer at idle, during the prompt and after separately killing each helper.
  The auth crash returned to the saver; the saver restarted with a new PID.
  Both recovery screenshots matched the idle PNG byte for byte.
- XSecureLock logged unexpected `_NET_WM_STATE` messages from Qt. Investigate
  before rollout. These samples do not rule out transient exposure. The test
  did not exercise real PAM, the Quickshell runtime, hardware or sleep.

Use [XSecureLock](https://github.com/google/xsecurelock#security-design) for
X11 grabs, desktop coverage and child supervision. Test in an isolated Xvfb
session running i3, first without a compositor and then with Picom. Exercise
both the saver and authentication windows, input forwarding, readiness and
child crashes. Compare actual screen captures at each transition. Use synthetic
input and a helper that cannot report success during rendering tests.

Before committing to this backend, verify competing grabs,
output changes, compositor restarts and supervisor failure. X11 can expose
content briefly on hotplug and cannot provide Wayland's input isolation.
Document residual risks and a tested TTY recovery procedure before daily use.

## 1. Shared scene and preview

- Put `LockScreen.qml` and its backdrop, clock, authentication, status, media,
  notifications and quote components in `linux/config/quickshell/lock/`.
  Keep the shared scene importable by plain Qt Quick. Isolate Quickshell
  services and Wayland imports in the host. Reuse `DesignTokens.js`, Lucide,
  typography and shared preferences without requiring a running bar.
- Start with the existing blurred, tinted wallpaper, greeting, time, date,
  weather and centered authentication area. Keep status compact. Show a
  reduced clock and status layout on secondary outputs. Move authentication
  when its display disappears, keeping only one active conversation.
- Provide a windowed preview with fixture data and no access to authentication.
  Test light/dark, compact/comfortable, 4:3, 16:9, 16:10, portrait, ultrawide,
  mixed DPI, missing artwork and long messages. Compare both hosts using
  identical fixtures and save screenshots of the validated builds.

## 2. Authentication

Use native PAM conversations. Keep credential handling out of the shared
presentation model, logs, arguments, preferences and general IPC. Clear input
on submit, timeout and cancel. Handle extra prompts, Caps/Num Lock, keyboard
layout, wrong passwords, retry policy and enrolled fingerprint readers.
Allow one attempt at a time. Only verified success may initiate unlock.
Cancellation, renderer exit and helper failure must leave the session locked.
Disable live reload while locked. Provide a minimal prompt if rich UI fails.

## 3. Platform hosts

1. **i3/X11:** package an XSecureLock `saver_` helper and an `auth_` helper.
   Embed Qt Quick into the supplied X11 windows. Keep native Qt glue small;
   use `qs_backend` for logic. The trusted auth helper alone interprets
   `authproto_pam` results; never forward a UI process's exit code as success.
   Validate the first-key policy, input routing, scaling, monitor changes and
   volume, mute and brightness shortcuts. Keep `xss-lock` integration.
2. **Hyprland:** start an independent Quickshell entrypoint using
   `WlSessionLock` and a surface per output. Verify installed API semantics,
   compositor confirmation, PAM, hotplug, scaling and locked-client crash
   recovery on Hyprland. Test that bar reloads leave the lock intact.

## 4. Supervision and sleep

Extend `linux/config/quickshell/backend/src/lock.rs` and retain
`linux/config/session/dotfiles-lock.service` (`Type=notify`). Route manual,
idle, logind and suspend requests through one supervisor. Deduplicate requests.
Only acknowledge readiness after native lock confirmation. Test the X11
sleep descriptor and Wayland confirmation separately. Refuse explicit sleep
on failed acquisition; test logind's bounded delay on external suspend.
Review timeout and child termination paths so a late acknowledgement cannot
tear down an acquired lock. Preserve sound, media pause, independent dimming
and brightness restoration. Never restart a locker after successful unlock.

## 5. Widgets and settings

`lock/x11/test --keyboard` exercises Caps Lock and the active XKB group
under the real input grabs. Each X11 renderer subscribes to XKB state.
The first renderer collects widgets, camera activity and PulseAudio changes.
Other renderers read only those presentation values over a per-lock abstract
Unix socket with same-UID peer checks. A disconnected reader falls back to
local collection. Authentication, input, grabs and wallpaper loading stay
independent, so losing the collector cannot authorize or prevent unlock.
Fingerprint unlock was manually verified by the user. `--blank` verified
that X11 blanking stops the saver and prompt while retaining both input grabs,
and direct password entry wakes and unlocks the virtual display.

The lock camera monitor sends initial activity and changes only. Device
opens, closes and hotplug wake it via inotify. Reconcile every four seconds
while idle to catch missed changes, or every second when active or coverage
is incomplete. The desktop webcam watchdog still receives its heartbeat.
In separate 20-second idle samples of one release monitor, voluntary context
switches fell from 20 to 5, messages from 20 to 0 and CPU from 2.05 to
1.23 ms. RSS was similar (15,796 vs 15,932 KiB). These exclude startup
and are not whole-locker measurements. An audio snapshot took 20 ms and
17 MiB peak RSS. The normal widget refresh retries exited monitors.
No camera or microphone is opened by the indicators. A running non-monitor
audio source indicates activity, including virtual inputs.

X11 reads `qs-backend session-lock widgets` asynchronously. Greeting,
cached weather, battery, network, daily quote, DND,
notification count and media metadata fade out during authentication.
By default only counts leave the backend for `show` and `redact`. Optional
previews include up to two application names and either a plain-text summary
(`show`) or “Content hidden” (`redact`). All other policies omit notifications.
Message bodies never reach the scene. The renderer watches notification state and uses the
existing clock tick for mixed sources without a common subscription.
This costs one bounded snapshot per minute. Notification changes refresh
only DND and count (30 calls: 0.25 s elapsed vs 0.45 s for full snapshots).
Run `linux/config/quickshell/lock/x11/test --widgets`
with the X11 test dependencies to exercise the layout and fingerprint flow.

X11 playback keys are opt-in. XSecureLock dispatches fixed play/pause,
pause, previous and next commands. The backend checks `allowMediaKeys`
on every press. `--media` exercises a disposable player inside Bubblewrap,
including disabling controls midway through password entry. Only local
artwork is rendered. VPN, audio and failed login status use the existing
NordVPN, WirePlumber and faillock readers. `faillock` records apply to the
account and can include attempts outside the locker.

### X11 performance checks

Use `linux/config/quickshell/lock/x11/test --bench` with the integration
dependencies. `BENCH_VIEW` selects an absolute renderer path in the private
mount namespace. `BENCH_DETAIL=1` logs process measurements; `BENCH_LONG=1`
adds a minute after the prompt times out. The fixture uses Xvfb at 1280×720,
the current wallpaper and a synthetic camera node. It sums process CPU ticks
(including reaped children), proportional memory and voluntary context switches
from `/proc` for the locker's tree. Xvfb and Picom are outside that tree.
The 5-second interval includes the idle hint fading. Compare like-for-like
runs; shared memory accounting depends on other running applications.

The first renderer shares status to avoid duplicate camera and audio
subscriptions and widget commands while the prompt covers the saver. Run
`--feed` to exercise a notification update, kill the owner in the sandbox,
observe the prompt resume collecting DND and verify password unlock.
The 3.5 s landscape crossfade draws at most once per 32 ms, skipping equal
8-bit opacity steps and applying one interpolated shade. Password, focus
and entrance animations retain Qt's default timing. The renderer maps large
allocations separately so old decode buffers are returned after a change.

At 100 ticks/s, three baseline runs had a median of 208 CPU ticks for the
4.5-second wallpaper-change window and 82,276 KiB PSS afterwards. With the
512 KiB mapping threshold, two runs took 102 and 104 ticks and settled at
61,199 and 61,638 KiB respectively. The prompt-open process count fell from
14 to 12. After the prompt timed out, a 61-second sample used 20 CPU ticks
and 36,191 KiB PSS. This includes XSecureLock's existing wakeups. Synthetic
X11 results do not establish laptop battery savings or physical DPMS behavior.

- Reuse `backend/src/lock/` for backdrop, theme, policy and event-driven data.
  Port battery, DND, privacy activity, weather, quote, MPRIS and album art.
  Filter notification data before rendering; verify existing redaction before
  adding preferences. Omit unavailable values. Avoid actions that open apps.
- Add subtle clock offsets between locks for OLED protection. Defer emergency
  power actions and interactive media controls until separately reviewed.
- Replace the approximation in `LockSettingsPreview.qml` with the shared scene.
  Follow `DESIGN.md` and reuse validated `system-settings/preferences.json`
  fields, shared atomic writes and session capability filtering. Separate
  preview from real lock actions. Retain existing settings where applicable.

## 6. Acceptance and rollout

Run Rust, Node, QML, settings, launcher, installer and service wiring tests,
Qt lint, ShellCheck for shell changes and whitespace checks. Independently
exercise both real desktops: manual/idle lock, duplicate requests, sleep and
resume, wrong and correct credentials, fingerprints where supported, renderer
and authentication crashes, unavailable backend, missing wallpaper, privacy,
hotplug, brightness restoration and bar restart. Inspect screenshots for
visual parity. A surviving process alone does not prove session security.

Benchmark acquisition, CPU, memory and wakeups against both existing lockers.
Provisional targets: under 500 ms acquisition, under 1% of one core idle,
under 150 MiB additional memory and 150–300 ms unlock transition. Stop
unnecessary work while blanked. Never delay protection for widgets or effects.

Roll out per session: isolated tests → opt-in → default → legacy removal.
Allow legacy fallback only on confirmed failure before acquisition. Retain
rollback until both sessions pass. Then update `linux/packages.yaml`, remove
obsolete launchers, templates, image generation and migration switches, verify
a clean install, and reconcile the README and `TODO.md`.

# A Quickshell greeter for greetd

The [greeter](../linux/config/quickshell/greeter.qml) hosts the shared
lock scene. [Login.qml](../linux/config/quickshell/greeter/Login.qml)
handles keyboard input and forwards one answer per prompt to Quickshell.
The installer preselects its caller unless given `--manual-user`. Escape
cancels and clears input. F2 cycles through installed i3 and Hyprland entries before
manual username submission or the first answer for the default user.
Failure retains the account for an explicit retry; after 60 seconds of
inactivity the form clears and only the configured default remains.

The Qt adapter reads the active XKB group and Caps Lock LED on the focused
Wayland connection. Cage uses `-m extend` with one persistent form sized to
the first output. Secondary outputs omit account and authentication details.
`-m last` crashed Cage 0.3.1 on teardown with two virtual displays, including
when the only client was `/bin/true`. Earlier explicit `-m last` installs
need a fresh installer run; sync preserves the administrator's config.
UPower supplies battery state. The unprivileged `qs-greeter` helper checks
logind permissions before presenting and again before invoking power actions.
It uses the caller's logind session for brightness. No extra grants are installed.
There is no idle polling: the existing minute tick drives the public greeting,
offline quote and optional public landscape every five minutes. Four baked
frames cover startup. Three isolated 1600×900 Fuji renders took 0.16–0.53 s
and peaked below 25 MiB RSS each. The greeter fades after launch acknowledgement.

## Staging and VM results

### Hyprland guest, 2026-12-30

An offline Arch QEMU/KVM guest used virtio-vga-gl, systemd/logind, stock
greetd PAM, Cage, the staged daylight greeter and `start-hyprland` 0.57.2.
It used a disposable account, a single installed session and minimal Lua
bindings for lock and logout. This exercises a real VT with virtual hardware.
The guest was assembled from package files; it did not run desktop provisioning.

- A failed password produced `auth_error` followed by a second error when
  Quickshell cancelled the closed conversation. Previously the next password
  could become a username in the journal. With the fix, Enter reopened the
  same account's password prompt and correct authentication launched Hyprland.
- The launcher acquired the session lock. A wrong password left it locked.
  Super+E could neither log out nor add text to the password. Successful
  authentication released the lock; Super+E then returned to a new greeter.
- Expiring the test account after login prevented unlock with a valid password.
  Removing expiry allowed that password to unlock. `pam_unix` logged a setuid
  warning during account checks in both cases. The guest needed Arch's normal
  mode 6755 on `unix_chkpwd`, lost when assembling the unprivileged image.
- Killing Cage while at login produced a fresh Cage and Quickshell instance.
  The [two-output capture](../screenshots/unified-lock/login-dual.jpg) comes
  from the separate Xvfb test. Physical readers, keyrings, full desktop hooks
  and suspend were outside this VM run.

### Staging and i3

Run `xvfb-run -a node linux/config/quickshell/tests/greeter-session.cjs
STAGED_GREETER --cage --audio` with the staged directory containing
`greeter.qml`. The test uses a mock greetd socket and two Cage outputs.
A private PipeWire server with WirePlumber and a virtual sink confirmed
that the media keys raised volume from 50% to 55% and muted the sink.
Omitting `--audio` also passed with no server. This does not establish
that the greeter account has access to the physical sound device.

From the repository root, stage a private copy for transfer into a test VM:

```sh
stage=$(mktemp -d)
make -C linux/config/quickshell/greeter native daylight DESTDIR="$stage"
```

Replace `daylight` with `WALLPAPER=/absolute/path/to/public.jpg` to
generate a stripped sharp/blur pair using ImageMagick. Without either the
scene uses its opaque fallback. Review the staged files before copying
`usr/` and `etc/` as root into a disposable guest; this replaces the guest's
greetd configuration. Install `greetd cage quickshell i3-wm xorg-server
xorg-xinit ttf-dejavu` and start `greetd.service` there. Use a separate
recovery console. Staging never enables a service or edits PAM. `stage`
alone copies the UI for installer tests without building the native components.
The installer additionally sets `GREETER_USER` when preselection is enabled.

Tested in an Arch QEMU/KVM guest with greetd 0.10.3, Cage 0.3.1 and
Quickshell 0.3.2 on one virtual display:

- A wrong password failed through PAM. Retrying with the correct password
  started Xorg and i3 on tty1, seat0. `loginctl` reported active X11;
  i3 had `DISPLAY=:0`, user Xauthority, the user bus and desktop identity.
- `i3-msg exit` returned to a fresh Cage and Quickshell. Escape during
  password entry returned to username entry. Killing Cage led to a new
  greeter, which accepted another login.
- A VM-only `pam_fprintd` trial with no reader started fprintd and fell
  back to password login successfully. This predates the optional installer policy.

The updated UI was exercised under Cage on Xvfb with one and two virtual
outputs and a mock greetd socket. The default account, Caps Lock and US Mac
layout, Escape, failure, explicit retry and debug launch worked. The mock
does not test PAM or physical hardware. An offscreen 15-second idle sample
without a wallpaper or login daemon measured zero CPU ticks for both UIs;
RSS was 109,024 KiB before and 124,328 KiB after. Main-thread voluntary
context switches were zero and one respectively. These are single samples.

The guest used stock i3. Hardware scans, keyrings, multiple outputs,
the dotfiles session hooks, suspend/resume and physical VT recovery remain
untested in that guest. The VM run covered regular i3. A subsequent Xvfb
test with the staged UI and a disposable greetd socket verified cancellation,
failed authentication, retry and the debug session launch request. Quickshell
0.3.2 logged unexpected success replies to cancellation but continued to
accept input and launch the selected session. The installed
[session client](../linux/config/quickshell/greeter/i3-session) additionally
loads X profiles, xinit hooks and X resources before executing i3.
Use [the installer](../linux/install/greeter) to select it for next boot.

## Host constraints

On 2026-12-29, `/usr/share/xsessions/` has only `i3.desktop` and `i3-with-shmlog.desktop`;
there's no `/usr/share/wayland-sessions/`. Normal i3 declares `Exec=i3`.
Preserve the [i3 startup hook](../linux/config/i3/main.conf#L33-L34)
that imports the display before [desktop services](../linux/config/session/README.md)
start. The existing login PAM configuration includes optional GNOME Keyring
and KWallet hooks; audit `/etc/pam.d/greetd` for equivalent behavior.

## Share the view, keep separate hosts

The [X11 lock plan](unified-lock-screen.md) describes XSecureLock's saver
and prompt, a separate fingerprint check for the current UID, and Hyprlock
on Wayland. Login must establish an account and start a session. Keep the
locker, its PAM helpers and its supervision out of the greeter.

| Feature | Login implementation |
| --- | --- |
| Clock, date, typography, fade, typing dots, rejection | Reuse [LockScreen.qml](../linux/config/quickshell/lock/LockScreen.qml) and [tokens](../linux/config/quickshell/DesignTokens.js). Parameterize “Start typing to unlock” and status text. Feed count and state only; the existing 16-dot cap still leaks length up to 16. Keep an option for constant feedback. |
| Sharp idle image, blur on entry, dimming, contrast, transitions | Feed [LockBackdrop.qml](../linux/config/quickshell/lock/LockBackdrop.qml) packaged sharp/blur pairs, shade and options. Keep an opaque fallback. For daylight, select public frames by local time. The [desktop scheduler, showcase and home cache](unified-lock-screen.md#x11-daylight-backgrounds) aren't available by assumption. |
| Fingerprint and additional challenges | Only show reader states reported by the login backend. See constraints below. |
| Widgets and settings | [Planned widgets](unified-lock-screen.md#5-widgets-and-settings) exceed today's shared scene. Package public defaults and offline quotes; battery can use a separately authorized system source. Omit private weather location, DND, privacy activity, notifications, MPRIS, art and playback controls. Never attach to a user's bus or read their preferences at login. |

## Greeter lifecycle

Use [greetd default_session](https://man.archlinux.org/man/greetd.5.en)
with a dedicated unprivileged greeter account. See the staged
[configuration](../linux/config/quickshell/greeter/config.toml).

Check the package account and paths first. [Cage](https://man.archlinux.org/man/cage.1.en)
runs one maximized application; `-s` allows switching to a rescue VT. Start
with a regular Qt Quick window, verify output coverage and focus on real
hardware, and keep one authentication controller across all displays.
Preserve the relative imports for tokens, backdrop and the fingerprint SVG
when staging files. Check Hack Nerd Font Mono availability outside home.

Use the installed [Quickshell 0.3.2 Greetd singleton](https://quickshell.org/docs/v0.3.2/types/Quickshell.Services.Greetd/Greetd/):

1. Select an account and a fixed session entry. A configured default account
   can preserve immediate typing once the first secret prompt arrives. Allow
   manual username entry. Call `createSession(user)` once per attempt.
2. Render `authMessage` text separately from the scene's generic state.
   When `responseRequired`, respect `echoResponse`, submit `respond()` with
   the answer once, clear the input and wait for the next event. Only send
   a count to the scene. Never assume a secret prompt is the last one.
3. On Escape or account change, clear input and call `cancelSession()`;
   wait for idle before restarting. Handle `authFailure` separately from a
   transport error. Never replay a credential or auto-retry failed logins.
4. Only `readyToLaunch` permits `launch()` with a fixed command array.
   Let Quickshell exit on launch acknowledgement. Verify Cage exits too;
   greetd waits for the greeter process to terminate before starting i3.

### Fingerprint parity

[The pam_fprintd manual](https://man.archlinux.org/man/pam_fprintd.8.en)
explicitly requires separate PAM processes for simultaneous fingerprint
and password authentication. The [greetd protocol](https://man.archlinux.org/man/greetd-ipc.7.en)
exposes one session under configuration with no method selector or way to
accept an external match. Running the lock helper alongside greetd cannot
authorize a login. Never launch a session based on its result.

`--fingerprint` adds a bounded fingerprint-first PAM policy to the reviewed
Arch stack only. The password path remains in place. `--password-only` reverts
the managed policy. Test on hardware with
password fallback, including absent hardware, no enrollment, timeout and
failed scans. Early typing stays hidden until the first secret prompt.
Enter requires an active prompt. An echoed challenge, cancellation, timeout
or successful scan clears the pending text. Show PAM text;
the protocol has no structured reader state, so avoid inferring a match from
localized messages. Check whether passwordless login leaves keyrings locked.
If immediate password entry during scanning is mandatory, treat that as a
separate authentication backend project requiring security review. Changing
the QML client alone cannot deliver it.

### What the host smoke test proved

In a local offscreen test, a temporary `ShellRoot` on qs
0.3.2 connected through `GREETD_SOCK` to a disposable Node Unix socket
mock. The observed [IPC exchange](https://man.archlinux.org/man/greetd-ipc.7.en)
was `create_session` for `demo` → secret prompt →
`post_auth_message_response` with `dummy` → success →
`start_session` with `['/usr/bin/true']` → success. This verifies the
installed QML binding through launch acknowledgement. No real greetd
daemon, PAM, VT or session ran. Both `/usr/bin/startx` and `/usr/bin/Xorg`
are installed.

A second mock sent `info → error → visible → secret → success`. Quickshell
acknowledged both informational messages automatically; QML only responded
when `responseRequired` was true. All four responses and the final launch
request arrived at the mock. Do not double-acknowledge informational events.

### The i3 acceptance test for greetd

[greetd](https://man.archlinux.org/man/greetd.1.en) starts the authenticated
command after the greeter exits. Run the graphical greeter under a dedicated
unprivileged account in a kiosk compositor that exits with it. Release the
seat completely. **Launching `i3` alone on the resulting VT lacks an X
server.** Test a fixed, administrator-owned session wrapper running as the
authenticated user with `exec /usr/bin/startx /usr/bin/i3` as the minimal
experiment. [startx](https://man.archlinux.org/man/startx.1.en) supplies X
and takes an explicit client; this host's `/usr/bin/startx` derives the VT
from the controlling tty. Verify tty ownership, logind seat, Xauthority,
`DISPLAY`, X11 session type, desktop identity and user bus. Restore required X initialization hooks in a client
script before `exec i3`. Verify logout tears down X and returns to a
working greeter. Repeat with the debug session and audit greetd's own PAM
stack for keyring behavior before switching the host.

## Safe rollout

1. Stage reviewed, root-owned copies of QML, JS and public assets outside
   home using the [greeter installer](../linux/install/greeter).
   No user-writable imports, command strings from text fields, credential
   logs or clipboard actions. Clear secrets on cancel, account change and
   failure. Keep one focused input across monitor changes.
2. Extend the mock with cancellation, disconnects and failed authentication.
   Check missing assets, scaling, keyboard layout, Caps Lock, focus, hotplug
   and keyboard-only recovery. Test compositor failure and VT reuse.
3. Test real login in a disposable VM first: wrong then correct password,
   both i3 entries, desktop services, keyring, lock/resume, logout and
   reboot. Test actual reader hardware separately, including absent reader
   and password fallback.
4. Verify a rescue TTY and record the active display-manager unit before
   cutover. Enable only greetd for the next boot during planned downtime.
   On failure disable greetd, re-enable the recorded unit and reboot.
   Leave the running desktop alone during development.

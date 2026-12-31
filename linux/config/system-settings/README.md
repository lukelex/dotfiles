# Portable system preferences

`preferences.json` is the authoritative, versioned configuration for System
Settings. The UI updates this tracked file directly; commit its changes and a
clone of these dotfiles inherits your preferences. No export/import step is
needed. As with the rest of this repo, install at `~/dotfiles` and reconcile the
normal desktop resources/services with dotpkg. Existing installations need a
user `systemctl --user daemon-reload` after updating the service definitions.

The format is plain UTF-8 JSON, two-space indentation, with a `version` field and
named sections. Reads and
writes validate types, ranges, and names; writes merge under a lock and atomically
replace the file. Invalid edits report an error in Settings and leave the shell's
last valid snapshot active. Fix the file to resume updates.

The desktop requires the Rust backend. Desktop resource sync builds it.
To rebuild manually, run `linux/config/quickshell/scripts/backend build` from
the repository root. Use `rebuild` to also restart an active Quickshell.
Restart the desktop session to update independent services. The old Python
selection is ignored. Rust generates the field metadata and validation rules
from `schema.json`. Python reference tests read the same schema.

### Adding keys on a running desktop

The shell watches `preferences.json` immediately. An older binary rejects new
fields with `Unknown preference key`. Teach the readers to accept the old file
with defaults first. Stage the new JSON outside the repo and test both versions
before changing the live file:

```sh
backend=linux/config/quickshell/scripts/backend
"$backend" rebuild
"$backend" run settings validate
DOTFILES_PREFERENCES=/path/to/proposed.json "$backend" run settings validate
```

After both pass, merge just the new keys into the current file so concurrent
desktop edits survive. Validate again. If a pull already introduced new keys,
rebuild and validate before removing any preferences. If validation still fails,
check the changed keys against `schema.json`.

## Automation

From the repository root:

### Open settings from the desktop

Right-click a bar indicator to open its settings on that screen. Run the
repository's `linux/scripts/settings` directly, or use `u_settings` once the
desktop helper links have been installed:

```sh
u_settings open audio
u_settings open display.nightTemperature
u_settings open notifications.privacy
u_settings search brightness
```

`open` requires an exact available page or preference. `search` uses the
interactive search box, including typo suggestions. Neither edits a preference.

### Preference commands

```sh
linux/config/quickshell/scripts/backend run settings get
linux/config/quickshell/scripts/backend run settings get input.repeatRate
linux/config/quickshell/scripts/backend run settings describe
linux/config/quickshell/scripts/backend run settings validate
linux/config/quickshell/scripts/backend run settings set input.repeatRate 40
linux/config/quickshell/scripts/backend run settings set weather.units '"imperial"'
linux/config/quickshell/scripts/backend run settings patch '{"display.nightTemperature":3500,"clock.firstDay":0}'
```

Values are JSON (including quotes for strings). `describe` returns the current
data and UI field metadata: key, label, type, range/choices, and supported session.
Use `DOTFILES_PREFERENCES=/absolute/path/preferences.json` for isolated tests or
an explicit alternate configuration; set it in the desktop session environment
so all consumers use the same file. Never write secrets into preferences.

The running shell watches the file, validates changes and updates the UI. It
applies input, idle and night-light backend changes automatically and reports
backend failures inline. Saved preferences remain available for retry/session
restart when a backend is unavailable. Without Quickshell, apply explicitly:

```sh
linux/config/quickshell/scripts/backend run settings apply input
linux/config/quickshell/scripts/backend run settings apply idle
linux/config/quickshell/scripts/backend run settings apply display
```

Input applies on shell startup and after Hyprland config reload. On X11 the
independent repeat helper reapplies the saved delay/rate after input resets;
Rust watches XKB controls and changes to the preferences file. Gammastep
and idle launchers read the file on startup, rendering tool-specific configs
under `$XDG_CACHE_HOME/dotfiles/settings/`. Do not edit these generated configs.
The older `gammastep/config.ini` and `hypr/hypridle.conf` describe legacy defaults;
the managed launchers now use preferences.json instead.

On i3/X11, install `xf86-input-libinput` for mouse/trackpad
configuration. The combined Keyboard, Mouse & Trackpad page shows properties
supported by connected libinput devices. Mouse and trackpad scrolling are
independent; pointer speed and acceleration apply to both. Quickshell listens
for XInput 2 hierarchy changes and reconciles once a minute (every 10 seconds if the
listener is unavailable). It reapplies saved settings on startup and after
reconnects. Device IDs remain runtime-only. Without Quickshell, run
`linux/config/quickshell/scripts/backend run settings apply-x11-input` explicitly.

## Scope

- **Wi-Fi networks:** System Settings → Connectivity → Wi-Fi networks explicitly scans while the
  tab is visible, and offers a scan-again action. Nearby rows retain stable ordering during scans;
  saved profiles remain manageable even when out of range. Connect saved profiles,
  add nearby open or personal-security networks (passwords go directly to
  NetworkManager and are not logged), and forget disconnected saved profiles.
  Wi-Fi power is explicit. Disabling Wi-Fi stops scans and cancels in-flight
  connection attempts through the existing timeout/state handler. Add hidden
  networks, configure PEAP/TTLS with MSCHAPv2 or EAP-TLS, and edit automatic
  connection, hidden status and IPv4 settings here. NetworkManager owns the
  connections and system credentials. Discovery uses native NetworkManager data.
- **Network authentication:** Quickshell starts `qs-backend network-agent` with a
  private reply pipe. NetworkManager can request a personal Wi-Fi password,
  802.1X password, private key password or password for OpenVPN, PPTP, L2TP
  and SSTP. Plugin-specific challenges and browser-based VPN logins require
  the provider's client. Agent-owned credentials use `secret-tool` and require
  an unlocked Secret Service provider. The shell does not store network
  credentials in preferences. Cancel or Escape declines a prompt.
- **Audio behavior:** separate volume and microphone key increments (1–25%, both
  defaulting to 2%). These affect `u_audio` increment/decrement commands, retain
  the 100% cap, and leave explicit levels, mute and device routing unchanged.
- **Connectivity preferences:** The Preferences tab keeps thresholds and timing under collapsed Advanced tuning. Bluetooth low-battery alerts can be disabled or given
  a 1–50% threshold (default 15%). Changes recheck connected devices without
  discovery scans. Already-warned devices do not replay on disable/re-enable;
  disconnect or recovery above the threshold rearms them. Unavailable battery
  data does not rearm alerts. Normal notification policies still apply.
- **Display brightness linking:** `display.linkBrightness` replaces the local
  `~/.cache/link-devices` marker. `u_backlight link-get` and `link-toggle` now read
  and write this portable preference. Enabling it does not change hardware;
  subsequent laptop brightness `set` commands also set the keyboard and available
  DDC displays. External-only controls and brightness key increments are unchanged.
  To carry an enabled legacy marker on another machine, set
  `linux/config/quickshell/scripts/backend run settings set display.linkBrightness true`.
- **Storage & mounts:** System Settings lists connected USB storage volumes and
  currently mounted non-system filesystems configured in fstab, including network
  shares. USB mount/unmount actions use UDisks; fstab mounts use normal `umount`.
  Neither action forces unmounting or powers off a device. `storage.usbAutomount`
  persists the USB automount preference (enabled by default). Disabling it
  affects future USB mounts without unmounting drives already in use; enabling it
  also mounts connected USB volumes that are currently unmounted.
  The Rust watcher subscribes to UDisks2 and checks the identity of any
  managed legacy udiskie process before retiring it. Login starts the watcher
  only if enabled.

- **Session & lock screen:** choose **Authentication → Unlock on** to place the
  Quickshell prompt on the focused display (the default), the primary display,
  or a named connector. Focus follows Hyprland's active monitor or the X11
  pointer when the prompt opens. Wayland uses the first reported screen as
  primary. The prompt stays put during entry unless its output disappears.
  The public login greeter selects its display independently.
  **Privacy & security → Show personal details** defaults to built-in panels
  only. Unknown connectors are treated as external. Choose **Never** to hide
  greetings, network names, media and notification previews on all displays.
  Notification counts and capture indicators have separate switches.
  **Clock and hints → OLED protection** is off by default. On the Quickshell
  lock screen it varies the clock position between locks. After one minute
  without input, the wallpaper fades to black. The clock and active capture
  indicators shift up to eight pixels horizontally and four vertically using
  the existing minute tick. The password field stays fixed. Wake restores
  the wallpaper without changing display brightness or power timers.
  Use **Fullscreen preview → Dim** to check the effect.
  Configure the greeting/username, daily quote,
  battery widgets, network/VPN/audio/DND status, capture activity, failed-unlock
  status, weather and media text/artwork. Each hidden widget is removed from the
  generated config so its helper is not invoked. Disabling media also hides its
  artwork; artwork can independently be hidden. Blur size/passes and brightness
  tune the existing wallpaper backdrop, preserving bright-wallpaper protection
  and the shared lock/greeter palette. All defaults reproduce the current look.
  Changes apply on the next lock without restarting an active locker.
  Authentication methods, fingerprint enrollment detection and lock-before-suspend are not
  configurable here. Idle timers remain in Lock & idle, and notification privacy
  remains in Notifications. Invalid preferences fall back to safe presentation
  defaults instead of stopping lock acquisition.

- **Wallpaper:** choose an image with the native file picker, choose a random-image
  folder, apply a random image now, restore the saved image, and select random or
  restore behavior at login. `qs-wallpaper` and `u_wallpaper` share `~/wallpaper.png`
  and the existing xwallpaper/awww backends. `u_wallpaper` (or `u_wallpaper random`,
  `change`, or `update` without a path) picks from the folder configured here.
  For random login wallpapers under `~/SeaDrive`, `u_wallpaper startup` keeps
  a local copy of the images under `$XDG_DATA_HOME/wallpaper-mirror` (default
  `~/.local/share/wallpaper-mirror`). After the first successful online login,
  startup tries that copy first and refreshes it in the background. Run
  `~/dotfiles/linux/config/quickshell/scripts/backend run wallpaper refresh`
  to populate it manually while mounted. Each source has its own copy;
  removing the mirror directory clears all copies without changing SeaDrive.
  In Wallpaper → Offline availability, enable other mounted folders,
  sync, or clear the current copy. Disabling storage stops use of the copy;
  clearing it leaves the source alone. Size limits apply to the next complete
  collection. Staging a refresh temporarily needs extra space. Every seven
  days the next sync copies all files again. Offline browsing includes nested
  folders. Favorites and automatic shuffle intervals are stored per folder on
  this computer next to the mirror. Rotation runs while Quickshell is running;
  it defaults to off. Set the interval and login behavior under Automatic rotation.
  Search the collection (including subfolders), favorites, recent or excluded
  images by filename. Sort by filename or modification time. Use Refresh to
  pick up files added while Settings is open. Thumbnails are generated on
  demand in `$XDG_CACHE_HOME/quickshell/wallpapers` (default
  `~/.cache/quickshell/wallpapers`); daily pruning keeps the newest 2,000.
  This disposable cache is separate from the full-size offline collection.
  Favorites and exclusions refer to the source path even when set offline.
  **Folders & collections** adds other local folders to browsing and shuffle.
  Only the primary folder is mirrored and used by the login command. Create a
  named collection, then use each image's actions menu to change membership.
  Removing a folder or collection leaves the originals in place. Choose a
  thumbnail size and use Filters for orientation or minimum resolution;
  filtering reads image headers in batches and may access a mounted source.
  These settings and schedules are local to the primary folder on this computer.

  Click or press Enter to preview. Arrow keys move between images, F toggles
  a favorite, Space opens a fullscreen preview and Escape dismisses it.
  Right-click or use the actions button to exclude an image from shuffle,
  open it, copy its path or target a display. Double-click to apply immediately;
  replacing individual assignments still requires confirmation with Apply.
  Select a display in the map or drop an image onto it to preview an assignment.
  **Crop and zoom** supports dragging, arrow keys, the wheel and a zoom slider.
  **Fit** can fill empty space with the average image color or blurred padding.
  Apply renders a copy and remembers framing for that image and display.
  **Span one image across displays** splits a canvas using the desktop's logical
  coordinates, including gaps. The panorama replaces individual assignments.
  Independent rotation can subsequently replace an individual tile.

  In **Automatic rotation**, choose **Light and dark** or **Time of day**,
  assign images, then start the schedule. Time entries use local 24-hour
  times, and the last entry carries over past midnight. The matching image
  replaces the default wallpaper, preserving other display assignments.
  Switch back to **Interval shuffle** to use the previous interval again.
  Applying to All displays removes individual assignments. Shuffle now targets
  the selected display. Automatic rotation can change the default image and
  run on separate intervals for connected displays. Setting an interval to Off
  leaves the last image in place. Favorites-only shuffle, exclusions and
  per-display repeat avoidance apply to Settings shuffle and rotation; the
  separate login and command-line actions keep their existing behavior.
  Pause for an hour, until local midnight or until resumed. Resuming starts
  a fresh interval. Optional battery and fullscreen checks defer automatic
  changes; fullscreen is checked on the focused application when a change
  is due, with another attempt a minute later.
  Reapply saved layout restores the saved images on connected outputs.
  Previous (Undo after a change) swaps the entire layout with the last one,
  including individual display assignments. The picker also records an undo
  step. Command-line changes invalidate it. Settings, the picker and login use
  Rust `qs-wallpaper` for display changes, history, collections, shuffle,
  thumbnails and offline sync. Build it with the other Quickshell binaries
  using `linux/config/quickshell/scripts/backend build`. The display transaction keeps
  the last 20 source URLs, one previous layout with image copies and named
  output copies under `$XDG_DATA_HOME/wallpaper-displays` (default
  `~/.local/share/wallpaper-displays`). The shared image remains the lock
  screen source.
  `u_wallpaper random FOLDER` overrides the folder for one selection; `change IMAGE`
  and `update IMAGE` apply a specific image. Random selection ignores non-image
  extensions, searches nested folders recursively, and prefers images at least
  as large as the focused Wayland or
  primary X11 display with a similar aspect ratio. If none match or the display
  size is unavailable, it picks from all supported images. Random selection
  never reapplies the saved image, even if another file has identical contents;
  it reports an error if no different image is available. Failures appear
  inline. Editing login preferences does not replace the live wallpaper.
  Shell-escaped spaces in folder paths are normalized before saving.
  Folder paths under your home are stored with `~` so they
  remain portable. Images themselves are not copied into the repository.
- **Power & battery:** individually enable the low, critical, urgent and final
  warnings and set their descending thresholds (defaults 15/14/10/5%). The latter
  three use critical urgency. Warning markers stay local, retain once-per-level
  discharge-episode behavior, and rearm on charging or recovery above the low
  threshold. Disabling a level does not clear prior notification history. Power
  profiles remain in Control Center; no automatic power-profile switching is added.
- **Connectivity → Preferences:** enable/disable stronger-saved-Wi-Fi suggestions,
  configure the weak and recovery thresholds, delay and minimum improvement.
  Defaults remain 25/35%, 15 seconds and 15 percentage points. Disabling suggestions
  stops weak-signal background scanning (panel-open scanning remains) and invalidates
  outstanding Switch actions. Delay changes restart pending checks; other choices
  immediately update eligibility without replaying an already-shown offer. No network switches occur without an explicit
  action; VPN stays in the Network popup and Wi-Fi profile discovery/management is in Connectivity → Wi-Fi networks.

- **Display:** day/night temperature, sunrise/sunset coordinates, brightness-key
  step, and volume/brightness/layout OSD duration. The night-light on/off action
  remains in Control Center; editing warmth doesn't enable an inactive service.
  Hyprland display properties also offer per-monitor 10-bit color. The toggle is
  grayed out when support or current depth cannot be determined, or the monitor
  does not advertise support. Advertised support does not guarantee link bandwidth
  at the selected mode: Apply uses the existing rollback trial, and Keep verifies
  the actual output depth. Save a confirmed layout to retain its color depth in
  the monitor profile. Older profiles preserve current depth; X11 does not expose
  this control. Kanshi reapplies saved depth through the monitor helper after
  applying the layout. Monitor changes and rollback use Hyprland's Lua
  `hl.monitor` API via `hyprctl eval`, matching the desktop configuration.
- **Lock & idle:** Hyprland dim/lock/display-off delays; i3 lock/display-off delays;
  existing fullscreen deferral and Hyprland microphone/camera deferral. A zero
  dim/display-off delay disables that timer. Lock delays remain positive; i3
  requires whole minutes. Deferral applies to idle locking, not explicit locking
  or the lock-before-suspend path. Microphone/camera checks retain the existing
  backend heuristics. `dotfiles-idle.service` supervises the graphical
  session and `dotfiles-lock.service` waits for the locker to acknowledge
  readiness before explicit sleep. Neither depends on the bar. The Rust
  launcher runs XSecureLock on i3 and the Quickshell session lock on Wayland,
  with Hyprlock as the Wayland fallback. On i3, start typing
  your password to open the prompt. The first character counts. XSecureLock
  uses `system-local-login` and its native prompt if the Qt host fails to start.
  With an enrolled fingerprint, touch the reader while the fingerprint icon is
  visible. Scanning starts automatically after locking. On i3, press Enter
  with an empty password to request another scan when the reader is idle.
  You can type a password while the scanner is reconnecting.
  The private `qs-fingerprint` PAM service uses `pam_fprintd` with three tries
  and no scan timeout, then checks the local login account policy.
  The 15-second input timeout clears the password field independently.
  See the [lock screen guide](../quickshell/lock/README.md) for recovery.
- **Input:** repeat delay/rate on both sessions; Hyprland pointer acceleration,
  sensitivity, mouse/touchpad scrolling, tapping and disable-while-typing.
- **Date & time:** Set Home and Away by searching for a city, country or
  time zone. Both start unset. The row menu lets you edit or clear a saved
  zone without changing system time. Local clocks follow the selected
  12/24-hour format and show day differences relative to the system zone.
  Switch uses the same authorization and readback as Change system time zone.
  Automatic suggestions label matching zones and still offer other
  destinations, with the same VPN checks and decline history.
- **Date & weather:** clock/date formats, first weekday, automatic IP versus fixed
  city (`City,CC`), and metric/imperial weather. Fixed location avoids IP lookup.
  Location/unit changes invalidate weather caches before fetching new values.
- **Desktop & bar:** compact/comfortable sizing, optional hover previews for
  click-accessible panels, and their close grace period. Notification history
  and device privacy hints retain hover access and the bell retains its DND click.
- **Notifications:** global preferences and per-app enabled/sound choices. Current
  preferred values were migrated from local settings. Notification/history content,
  GitHub read markers, and timed DND overrides stay local. Qt's notifications.conf
  remains a runtime mirror for existing consumers; the JSON takes precedence.

Custom notification audio paths refer to files; cloning a path does not copy an
external audio file. Keep shared sounds in the repository when portability matters.

OpenEffects state (effect enabled/bypass state and selected camera) is stored only
at `$XDG_CONFIG_HOME/openeffects/state.toml`. It is not managed by dotpkg or
tracked in Git because it describes machine-local hardware and runtime state.
Run `./linux/install/sync --refresh-manifest` once after updating; sync detaches
existing links to the former tracked state file by copying their current contents
into the local config before reconciling resources.

Validation: `node --test linux/config/quickshell/tests/*.test.cjs` exercises the
store with temporary files and mocked backends, never changing live preferences.

## Monitor setups

`monitor-profiles.json` stores named, session-specific layouts and the automatic
switching preference. It includes the existing kanshi setups and imported
autorandr profiles. Each output records its connector, stable identity (EDID on
X11, description on Hyprland), enabled state, mode, refresh rate, scale,
orientation, logical position and X11 primary flag. Connector matching is the
fallback for older profiles without a hardware identity. For duplicate identities,
the saved connector disambiguates; unresolved ambiguity is reported rather than
applying to the wrong display.

The Monitors page selects saved setups, shows which are active/available, lets you
drag displays with edge snapping or enter precise positions, and identifies
physical displays with temporary labels. Saved layouts retain disconnected
devices. Changes stay in a draft until **Apply**; save/update uses the confirmed
layout. Rename/delete only change the profile store. A preferred profile wins
when multiple setups match the same hardware.

**Apply** starts an independent rollback process before touching outputs. You
have 20 seconds to keep the layout; closing Settings or reloading Quickshell does
not cancel the guard. Failed applications and expired confirmations restore the
previous layout. If a dock disappears, recovery uses a remaining connected panel
and, if needed, its advertised mode. The guard retries backend failures. Trial
state, native generated files and temporary manual overrides live in a
session-specific runtime directory, outside Git.

Desktop autostart and i3 use `quickshell/scripts/backend run displays`. The
Rust session owner listens
for RandR, Hyprland and profile changes. `qs-backend monitors` handles discovery,
validation, profile edits, apply, verification and independent rollback. The
session owner selects native autorandr
layouts on X11, supervises a generated kanshi config on Hyprland and checks DRM/lid
state every three seconds without querying the display server while idle.
Existing autorandr postswitch wallpaper/feedback hooks run
after manual confirmation and automatic changes. Gamma and software brightness
are excluded from autorandr application so monitor edits preserve night light.

If autorandr reports a connected X11 screen without EDID, the inventory shows
its connector and modes. A connector alone cannot identify a replacement
monitor, so new trials and automatic profile matches require the missing
identity to return. Recovery can still use the connected screen.

The manager stops its kanshi child during trials. A kept manual layout remains
until connected hardware changes; automatic switching will not immediately undo
it. An unmanaged kanshi process is reported instead of starting a competing
instance; restart an older Wayland session after updating autostart. The new
autorandr `block` hook prevents distro hotplug invocations of `autorandr --change`
from fighting the manager. Explicit `autorandr --load` remains available. The
manager links the hook if missing and preserves/reports conflicting custom hooks.

```sh
linux/config/quickshell/scripts/backend run monitors snapshot
linux/config/quickshell/scripts/backend run monitors validate
linux/config/quickshell/scripts/backend run monitors import
linux/config/quickshell/scripts/backend run monitors rename office 'Office dock'
linux/config/quickshell/scripts/backend run monitors automatic false
linux/config/quickshell/scripts/backend run monitors details DP-1
```

`save` accepts a profile JSON object, plus an optional existing name to replace.
`apply` accepts an output-array JSON value and returns a trial token; `keep TOKEN`
or `revert TOKEN` resolves that trial. `import` reads existing user autorandr
profiles without overwriting duplicate names; `import-autorandr DIRECTORY` prints
an import preview without writing. `start` starts the manager for the current
session while preserving the existing layout until a hardware change. Use
`DOTFILES_MONITOR_PROFILES` to point all consumers at an alternate complete store.

**Link details** is a read-only, on-demand snapshot. On X11 it shows the current
pixel clock, reported subconnector/link status, and an explicitly labeled 8-bit
RGB bandwidth estimate including blanking. EDID supplies the monitor's advertised
HDMI TMDS limit when present, on either session. This is not negotiated link
capacity: docks, cables, color format/depth, encoding and DSC matter. Unavailable
active color depth, DSC and negotiated capacity remain marked “Not exposed”;
there is no misleading utilization percentage. No debugfs permissions are changed.

Tests cover native config rendering, identity matching, malformed/unsupported
layouts, duplicate monitors, profile preference, manual holds, disabled automation,
independent rollback, partial failures, hot unplug and EDID/link interpretation:

```sh
python3 linux/config/system-settings/test_monitors.py
```

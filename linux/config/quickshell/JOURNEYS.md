# Daily bar journeys

These are requirements for agents and reviewers. Read the relevant rows **before**
editing. Each arrow is a user decision; omit unnecessary steps. The listed path
must work without opening Settings. The last destination is optional and must
preserve the user's context. Use direct bar entries for dedicated panels.
Control Center retains its quick controls, system readings and tray.

Hover reads without taking focus. Click pins dedicated panels; the bell retains
one-click DND and Control Center retains its hover dismissal.
Right-click shortcuts and header gears open configuration on the originating
screen. Generic Settings opens Overview. Never execute an action on navigation.
Show pending work immediately, confirm observed results, keep errors with the
target and permit retry. Escape cancels the innermost operation first. If a
target vanishes, recover focus without choosing a replacement.

## Contracts

Planned rows describe outstanding work. Implemented means code exists with
automated coverage of at least part of the journey. Verified requires exercising
the entire row, including recovery and the optional handoff, on both sessions.
Test names are relative to `tests/` and indicate coverage, not a visual pass.

| ID | Intent | Entry → primary path | Completion and recovery | Optional Settings destination | Status | Test |
| --- | --- | --- | --- | --- | --- | --- |
| TIMER-01 | Check running timers | Pickbolt → timer: → read time remaining | Expired timers disappear; enter a duration to start another or select Cancel to stop one | None | Implemented | pickbolt.test.cjs |
| BAR-01 | Find a control | Bar icon → corresponding panel | Open on this screen; Escape dismisses pinned panels | Contextual gear or Sliders → Overview | Implemented | bluetooth-panel.test.cjs |
| BAR-02 | Switch tasks | Workspace → occupied or empty slot | Focus follows compositor; urgent markers survive | None | Implemented | bar-layout.test.cjs |
| WALLPAPER-01 | Change the desktop background | Wallpaper → Photos or Dynamic → preview → Apply | Cancel or Escape discards the selection; retry a failed change without losing it | Wallpaper → display and schedule | Implemented | tst_WallpaperGallery.qml |
| SOUND-01 | Join a call | Sound or active mic → choose output and input → check level | Mic entry reveals input; mute and retry here | Sound → corresponding device | Implemented | audio-output-center.test.cjs |
| SOUND-02 | Quiet just one app | Sound → active stream → volume, mute or route | Only selected stream changes; stop editing on removal | Sound → selected stream → channels and amplification | Implemented | audio-mixer.test.cjs |
| NETWORK-01 | Get online | Network → saved or nearby Wi-Fi → password if needed → Connect | Connection confirmed; retry in place; clear credentials on cancel | Wi-Fi → hidden or enterprise setup | Implemented | wifi-settings.test.cjs |
| NETWORK-02 | Use a cable | Network → Ethernet interface → connect | Distinguish link and internet; show missing cable | Network → Ethernet | Implemented | connectivity.test.cjs |
| VPN-01 | Reach a private service | VPN shield → NordVPN destination or saved VPN/WireGuard profile → connect, switch or disconnect | Show observed status; refresh and retry failures without acting on a replacement | Network → VPN | Implemented | journeys.test.cjs |
| BLUETOOTH-01 | Reconnect headphones | Bluetooth → saved device → Use for audio | Confirm connection separately from routing; retry | Bluetooth → device details | Implemented | bluetooth-panel.test.cjs |
| BLUETOOTH-02 | Pair a new device | Bluetooth → Add device → select → confirm prompt | Stop discovery on exit; cancel or retry here | Bluetooth → device details | Implemented | bluetooth-manager.test.cjs |
| NOTIFICATIONS-01 | Catch up | Bell preview, Control Center → History or Super+Ctrl+N → read, open or dismiss | Failed activation restores position; Clear all offers Undo | Notifications → corresponding app | Implemented | notification-center-actions.test.cjs |
| NOTIFICATIONS-02 | Focus | Bell click or center → DND or sound mute | Preserve history and independent controls; no replay | Notifications → Quiet hours | Implemented | notification-preferences.test.cjs |
| NOTIFICATIONS-03 | Silence one sender temporarily | Card, group or Temporarily muted → duration | Show expiry; allow early unmute after clearing history | Notifications → corresponding app | Implemented | notifications.test.cjs |
| POWER-01 | Conserve battery | Battery → remaining time → power profile | Confirm profile or show failure; omit unavailable controls | Power & battery → limits and history | Implemented | power-panel.test.cjs |
| DISPLAY-01 | Adjust lighting | Sliders → brightness, night or dark mode | Confirm adjustment; prevent duplicate requests | Displays → brightness or night color | Implemented | control-center.test.cjs |
| IDLE-01 | Present without locking | Sliders → Keep awake | Show inhibitor status; toggle off here | Idle & locking → timing | Implemented | control-center.test.cjs |
| TODAY-01 | Plan the day | Clock or date → calendar and forecast | Show freshness; retry stale weather | Clock & weather → location | Implemented | today-center.test.cjs |
| TIME-01 | Switch time zones | Detected zone → accept or decline | Recheck before applying; suppress declined zones until Monday | Date & time → compare, edit or switch Home and Away | Implemented | time-zones.test.cjs |
| MEDIA-01 | Control playback | Clock → player → pause, resume or seek | Reflect actual player; handle player exit | Sound → Applications | Implemented | today-center.test.cjs |
| PRIVACY-01 | Identify capture | Mic or camera → inspect apps; mic → mute | Distinguish unavailable monitoring from inactivity | Sound → Microphone | Implemented | recording-applications.test.cjs |
| DEVICE-01 | Check peripherals | Headset or gamepad indicator → inspect battery | Label unknown charge; handle unplug | Gamepads → input test | Implemented | tst_GamepadSettings.qml |
| SYSTEM-01 | Check load | Sliders → System | Show load and available temperatures immediately | Overview | Implemented | control-center.test.cjs |
| SESSION-01 | Leave the desk | Avatar → session command → confirm when destructive | Cancel safely; lock before suspend | Users → current profile | Implemented | tst_AccountControls.qml |
| FINGERPRINT-01 | Manage my fingerprints | Users → Fingerprints → add, verify or confirm removal | Refresh enrolled fingers after changes; cancel scans or retry failures | Users → Fingerprints | Implemented | tst_Fingerprints.qml |
| TRAY-01 | Access background apps | Sliders → tray → app menu | Menu stays open across pointer crossing; Escape returns | Startup applications | Implemented | control-center.test.cjs |
| EFFECTS-01 | Toggle audio effects | Effects indicator → toggle | Report actual state; omit unsupported control | None | Implemented | open-effects.test.cjs |

## VPN-01 acceptance example

Hover the shield beside Network to inspect status. Click to pin, or invoke
`quickshell ipc call bar openVpn` on the focused screen. Opening the panel
must neither change a connection nor start Wi-Fi scanning.

- With NordVPN installed, choose a destination, then connect. While connected,
  select a different destination and Apply. Confirm the observed location.
- Offer the last three distinct country choices above the picker, newest first.
  Persist locally across restarts. Omit unavailable countries. Selecting a
  recent destination still requires Connect or Apply. Recommended and automatic
  status updates do not replace saved choices.
- Without NordVPN, saved VPN and WireGuard profiles must still work. Connect
  one, check the reported state, then disconnect that same activation. If the
  profile changes externally, refresh before retrying. Show an empty state when
  no profiles exist. A provider error must not disable the other provider.
- Gear and right-click open Network at VPN. Escape closes the pinned panel.
  Opening Network or Bluetooth must not start VPN monitoring.

## NOTIFICATIONS-03 acceptance example

Given two enabled senders, mute A for 30 minutes at 10:00. At 10:29 A still
adds unread history but has no popup or sound; B follows its usual policy.
At 10:30 only new deliveries regain normal eligibility. Suppressed records
never replay. Repeat with replacements, DND, restart, suspend past expiry,
changing duration and early unmute. No portable preference changes. The
15 min, 30 min, 1 h, 4 h and next local midnight choices replace the deadline.

## Regression checks

Run `node --test linux/config/quickshell/tests/*.test.cjs` from the repository
root. `journeys.test.cjs` checks the required IDs, table and suite references,
VPN routing, Wi-Fi selection and saved tunnel activation. The header
tests exercise context selection and the notification suite simulates expiry.
Each changed path also needs a test that exercises the changed behavior.
An existing suite reference alone cannot establish that a journey works.

Run `node linux/config/quickshell/tests/visual/panels.cjs NEW_DIRECTORY` for
the offscreen panel checks, including Bluetooth pairing and timed mute.
Run `python3 -B linux/config/quickshell/tests/visual/settings_pages.py NEW_DIRECTORY`
for Settings, including the stream handoff. Use separate output directories
outside the checkout. See `DESIGN.md` for image comparison and fixture limits.

## Manual acceptance for every row

Exercise direct and alternate entries with pointer and keyboard, preview to
pin, Escape, outside click, missing capability, pending, failure and retry.
Check first-screen discoverability with long lists, narrow and normal sizes,
both palettes and densities, i3/X11 and Hyprland/Wayland, and two screens.
Open configuration and check focus, destination and unchanged state on exit.
Use synthetic fixtures for actions with side effects. Record gaps by ID.

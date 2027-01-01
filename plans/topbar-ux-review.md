# Topbar review: keep the intended device and action in view

**Implementation update, 2027-01-01.** The first three findings below are
fixed in the working tree. Control Center → History and Super+Ctrl+N open
notification history. Wi-Fi failures follow the network object, Sound errors
appear by the affected device or adjustment, and the narrow Night mode and
Bluetooth labels fit. The revised panel suite passed 138 tests, including
keyboard access to Disconnect on a short screen. The controller replacement
case now lives in `tests/tst_HeadphoneBattery.qml`.

The findings below describe the original audit. The VPN shield remains
neutral because the closed panel lacks a fresh view of all providers.
Whole-bar measurements and live session checks remain open.

## Evidence and scope

Reviewed the working tree at `1fbd23c2` against the [daily journeys](../linux/config/quickshell/JOURNEYS.md)
and [design system](../linux/config/quickshell/DESIGN.md). The [panel runner](../linux/config/quickshell/tests/visual/panels.cjs)
produced 132 synthetic captures and passed 137 Qt tests. I inspected
representative normal, empty, failure and expanded views across both themes,
at 300px and normal widths (432px, 640px for Today). The capture names below
come from `node linux/config/quickshell/tests/visual/panels.cjs NEW_DIRECTORY`.

The runner substitutes the window host, tray and services. I reviewed the bar,
session controls, privacy hints, tray and timezone prompt in code. I tested
gamepad replacement separately with offscreen Qt. Real screen transitions,
focus grabs, hardware, screen readers and interaction speed still need live
verification. The proposed priorities reflect impact and reproducibility.

## First three fixes

### 1. Keep Input test bound to the original controller

**Reproduced offscreen.** In [GamepadDetails.qml](../linux/config/quickshell/GamepadDetails.qml#L21),
the repeater tracks the device count. Each card reads the device currently at
its index. A same-length update keeps the pressed button alive and changes the
ID used by its click handler.

1. Render one USB controller named “Generic controller”, ID A. Record calls to
   `openSystemSettings`.
2. Press and hold **Input test…**. Replace the list with one identically named
   controller, ID B. Wait for rendering and release on the same button.
3. The recorded destination was `pad:B`. The expected result is no navigation.
   This opens the wrong Settings page; the test did not send controller input.

Key the interaction by device ID. Cancel a pending press when that ID vanishes
and return focus to Close. Preserve focus on A through a reorder. Use
[ConnectionDeviceList.qml](../linux/config/quickshell/ConnectionDeviceList.qml)
as a reference for identity and focus recovery. Test a swap, a reorder, an
ordinary battery update and keyboard activation. Keep the existing behavior
that closes the panel when the last controller disappears.

### 2. Give notification history a dependable entry point

**Code finding.** The [bell](../linux/config/quickshell/Bar.qml#L1884)
always schedules a preview, even with **Open panels on hover** disabled.
[NotificationCenter.qml](../linux/config/quickshell/NotificationCenter.qml#L13)
also overrides the configured close delay with 250ms. Click and the accessible
press action toggle DND; right-click opens Settings. There is already a
`qs ipc call notifications toggleCenter` command, but I found no corresponding
binding in the checked-in i3 or Hyprland configuration.

Provide a visible **Notification history** command in Control Center and a
keyboard route to the existing handler before gating the preview. Open on the
originating screen for a pointer action and the focused screen for a shortcut.
Preserve one-click DND and name that action explicitly for assistive technology.
Use the configured grace period. Keep the dot's current meaning (active popups)
distinct from the unread history count.

**Pass condition:** With hover disabled, crossing the bell leaves the current
panel alone. History opens without changing DND. With hover enabled, test the
200ms and 2000ms settings, crossing into a sender menu, Escape, Clear all and
Undo. Check both monitors.

### 3. Reveal the complete expanded Bluetooth action

**Rendered finding.** In `dark-300-expanded.png`, **Disconnect** is cut through
the text just above Saved devices. The rest of the panel fits on screen.
[BluetoothControls.qml](../linux/config/quickshell/BluetoothControls.qml#L113)
caps each device list at 38% of available height, bounded to 150–320px.
The list can scroll, but the first view gives little indication that it should.

Allow an expanded connected device to use spare panel height. When scrolling
is needed, reveal a whole focused action within the inner list. Preserve the
device heading and the reading position when battery or route data updates.
Test the actual button bounds against the clipped viewport after expansion and
Tab, then collapse and confirm focus returns to the same device. Retain the
separate connection and audio-routing actions and the “last known” charge label.

## Remaining panel priorities

| Panel | Evidence | Recommended change and check |
| --- | --- | --- |
| Network | `Network-dark-300-normal.png` fits signal and traffic well. In `Network-dark-432-problem.png`, the Office failure appears under the section heading while Home is active. | Put the failure beside Office when its identity is known. Keep a section fallback if it disappears. Test duplicate SSIDs on different adapters and a rescan during password entry. |
| Sound | `Sound-dark-300-problem.png` places a synthetic output failure below the microphone controls. `AudioOutputCenter.qml` has separate service and controller error slots. | Route target-specific failures to the affected device, keeping global errors separate. Verify with the actual error source and a long application list. Retain the existing per-stream mixer and privacy mute. |
| VPN | `VPN-dark-432-problem.png` shows NordVPN unavailable while Office is connected. The bar shield changes with panel visibility. `Bar.qml` scopes provider monitoring to particular views. | Keep the providers independent. Only mark a tunnel active if fresh observations are available while closed. Test stale state, multiple profiles and provider failure. Keep recent destinations as selections requiring Connect or Apply. |
| Power | `Power-dark-300-normal.png` keeps remaining time, watts, limit and history readable. Three profile choices stack vertically. | Keep the stacked fallback. Try a measured single row only where all labels and the selected mark fit. Test charging paused, unknown time, profile failure and 100%. Defer a persistent percentage until the bar width test below. |
| Control Center | `Control-light-300-empty.png` truncates “Night unava…”. System readings already include load and temperatures. | Keep the label “Night mode” and expose availability on a second line or in the same unavailable-state message. Verify 300px, long idle timeouts and missing brightness. Keep the existing hover dismissal and tray menu behavior. |
| Calendar and weather | `Today-light-300-problem.png` stacks forecast, stale status, refresh error and recovery above playback. | Combine freshness and failure into one short message with Retry beside it when space permits. Keep the last forecast visible. Test a long city name, non-current month, return to Today and a short screen. |
| Media | `TodayCenter.qml` excludes other playing players and duplicate tracks from the two suggestions. `activateMediaPlayer` can pause the current player. Seeking already checks the original player. | If simultaneous playback needs support, offer an explicit player chooser separate from playback actions. Test two playing sources, identical tracks, player exit mid-press and unavailable progress at 360–459px. Preserve the seek guard. |

## Whole-bar checks before adding more indicators

- **Workspaces, resize mode and clock:** `Bar.qml` reduces the centered clock's
  available width as either side grows. The clock disappears when time alone
  no longer fits. `HeadphoneBatteryModule.qml` repeats a percentage and reserves
  bolt space per device. Render the complete bar at 800, 1024 and 1366 logical
  pixels, both densities, with resize mode, long dates, multiple gamepads,
  headphones and recording indicators. Measure overlap and clock visibility.
  If space runs out, summarize peripheral readings first, retaining low-charge
  warnings and device names in the panel. Avoid extra separators for now.
- **Avatar and session:** preserve confirmation for destructive actions. Check
  that Escape backs out of confirmation first, Cancel receives safe focus,
  and a capability disappearing cannot transfer a press to another command.
- **Microphone, camera and effects:** retain the direct microphone route and
  read-only camera identity. Test missing monitoring, muted recording and two
  simultaneous apps. Check pending, bypass and error states for effects with
  color removed. Keep privacy indications visible when the bar is crowded.
- **Tray and timezone:** test pointer crossing into a tray submenu and Escape
  back to its opener. `TimezoneSuggestion.qml` requests focus when shown and
  treats Escape as rejection. Verify interruption while typing or entering
  Wi-Fi credentials before deciding whether to defer the prompt.

## Implementation sequence

1. Add the replacement test and fix gamepad identity. Cover the bell's alternate
   entry and hover preference together. Add Bluetooth viewport assertions.
2. Address narrow labels and error placement. Extend the fixture with long
   names, unavailable capabilities and live updates while a control has focus.
3. Verify the whole bar and window behavior on i3 and Hyprland. Record focus,
   dismissal and screen ownership for hover, click, keyboard and right-click.
   Keep the documented bell and Control Center exceptions.

Defer global wheel adjustments, extra charts and new shared components until
there is a demonstrated gap. Wheel input already has a scrolling role inside
device lists. A new status indicator also needs a reliable source of current
state and a measured width budget.

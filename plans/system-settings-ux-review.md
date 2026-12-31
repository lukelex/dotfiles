# System Settings: make the current state easy to scan

**Recommendation:** Start with the narrow sidebar, the shared page header and the copy beside controls. Then use Lock screen and Privacy to test how much information a preview or a compact row can carry. Most of the icons needed are already installed.

## What the review covered

I inspected the current working tree, including the pending Settings and Wallpaper changes. I reviewed the rendered first view of all 27 destinations and both Displays tabs, sampled minimum-size and alternate-session views, and read the QML for interactions, help, disclosures and states beyond those captures. The [visual fixture](../linux/config/quickshell/tests/visual/settings_pages.py) produced 240 captures across X11/Wayland, light/dark and 960×760/420×480. It passed 24 tests with one warning: the mock Process lacks `signal()` at `UsersSettings.qml:329`. The fixture uses synthetic data. Some devices were unavailable or still loading. I didn't exercise live hardware, authentication, screen readers or real desktop sessions. These are design judgments, not measured user behavior.

Three patterns already work well:

- **Notifications** shows what a closed section contains: `Quiet hours   Weekdays · 22:00–08:00 ›`. The value helps decide whether to open it.
- **Appearance** shows two samples with names and a selection mark. **Clock & weather** previews the actual format. Both explain a choice before the user commits.
- **Overview** aligns facts and uses thin tracks for measured capacity. It leaves space for the value instead of illustrating every noun.

## First changes, in order

| Priority | Evidence | Change and acceptance check |
| --- | --- | --- |
| 1 · Navigation | At 420 px the labels disappear. Privacy and Lock screen both become `lock`; Date & time and Clock & weather both become `calendar`. Desktop & bar and Environment look like two gears. | Change three mappings below. Every destination should have a distinct silhouette in the collapsed rail, with the page name available on focus and hover. |
| 2 · First usable screen | On Environment at 420×480, Refresh occupies a row, six lines of instructions precede the inputs, and Save is below the fold. On Updates, Refresh competes with Check for updates. | Put the refresh icon beside the page title when it fits. Show feedback only when there is feedback. Put the security warning at the value field and timing beside the scope switch. Aim to show Save without scrolling at default zoom. |
| 3 · Readable state | The Ethernet card can read `Ethernet / Ethernet / Disconnect Ethernet`. Diagnostics repeats Open six times. Privacy spends three full cards on three observations, pushing the screen capture limitation out of view at minimum size. | Give each row a name, observed value and one action. Verify that someone can tell whether a cable is connected or capture monitoring is unavailable without interpreting a button. |
| 4 · Long pages | Lock screen alone owns 41 of 100 schema fields, across ten groups before session filtering. A large sample and preview tools precede those groups. Idle repeats the meaning of its microphone and camera switches underneath each one. | Give secondary groups value summaries, place exceptional guidance with its control, and remove duplicated explanations. Search and direct links must expand and focus the same editor. |
| 5 · Repeated lists | A full card per default app role, a newline-separated package list and repeated device commands all make comparison harder as the lists grow. | Use aligned rows and dividers. Test with 20 apps, long names and changed or missing devices. Keep Add, Check and relevant filters ahead of the list. |

## Where icons earn space

Use the existing [Lucide assets](../linux/config/lucide/svg/) and `LucideIcon.qml`. These names were checked against the local directory. Keep page icons stable even when state changes; put live readings in the page or existing sidebar summary.

| Place | Use | Reason |
| --- | --- | --- |
| Privacy / Lock screen | `shield` / `lock` | Monitoring and permissions versus the locked session. |
| Clock & weather / Date & time | `cloud-sun` / `calendar` | Forecast and formatting versus system time. |
| Desktop & bar / Environment | `layout-panel-top` / `cog` | The top strip depicts the actual bar. If the gear still reads as Settings, try an upstream terminal glyph for Environment. |
| Wi-Fi and Bluetooth lists | Existing `wifi-low`, `wifi-fair`, `wifi-good`, `wifi-high`, `wifi-off`, `bluetooth-connected`, `bluetooth-off` | Use the panel's existing state mapping. Reserve `off` for a disabled radio. Keep “Out of range”, “No adapter” and connection errors explicit. Signal strength says nothing about internet access. |
| Lock screen groups | `key-round` Authentication, `file-image` Backdrop, `gauge` System status, `shield` Privacy, `play` Media | The current monitor glyph recurs for Authentication, Accessibility and Backdrop. Add upstream `accessibility` for the remaining group if needed. |
| Recurring commands | `refresh-cw`, `copy`, `x`, `ellipsis` | Icon-only works for a familiar command with one obvious target. Give it an accessible verb and object, a focus/hover hint and a stable target. Use `chevron-right` for navigation/disclosure, never to execute a change. |
| Actions with consequences | Keep **Apply**, **Keep changes**, **Revert**, **Forget**, **Unmount**, **Clear history**, **Install** and **Remove user** as text | A check mark, trash can or power symbol cannot explain scope, reversibility or whether data will be lost. |

**Custom graphics worth trying:** build small data-driven previews in QML with the existing palette. A static SVG cannot show the selected option or a changing layout.

1. **Notification corner:** reuse the existing sample monitor. Show the toast rectangle at the chosen corner. If the sample becomes interactive, keep the named corner choice keyboard accessible and bind both to the same editor. No second set of four icons.
2. **Unlock display:** use two outlined screens and one small `key-round` marker in the existing sample. Label the rule “Focused display” or “Primary display”. A specific connector can be shown when known. Never imply that a dynamic rule always targets the laptop.
3. **Natural scrolling:** show a finger/wheel arrow alongside a content arrow, with a short caption describing direction. Try this only if the one-line explanation still confuses users. Check both directions at compact size without animation.

For a missing static symbol, prefer an upstream Lucide asset with its license. Draw a custom variant only if the difference remains legible at 16–20 px. Test both palettes, grayscale and keyboard focus. Keep the existing 20 px section icons and 32 px header targets. Blue section icons identify groups; selection needs a separate shape or check. Avoid a new icon beside every preference, colored status pills on every row, or smaller type to fit more prose.

## Three proposed layouts

Values below are examples. Brackets denote controls; icon names stand in for artwork.

### Privacy: make the limits visible with the reading

```text
shield  Capture activity
  mic       Microphone        Firefox                 [Sound ›]
  webcam    Camera            Monitoring unavailable
  monitor   Screen sharing    No activity detected
            Only identifiable PipeWire streams appear here.
            Direct X11 capture and some tools are invisible.

clock   Recording history                         [7 days ▾]
        Up to 100 changes on this device, including apps and times.
        Turning history off erases saved entries.      [Clear history]
```

At narrow widths, stack the state under the resource and wrap the caveat directly beneath Screen sharing. List all active apps on demand if necessary. Never turn “No activity detected” into a green safety check. Keep the distinction between saved history and events observed while the page is open.

### Lock screen: show the effect, then the exceptions

```text
Lock screen                                    Applies on next lock
  [Lock] [Login]                              [Fullscreen preview]
  ┌──────────── sample of selected screen ─────────────┐
  └────────────────────────────────────────────────────┘
  key-round  Unlock on                            [Focused display ▾]
  shield     Personal details                     [Built-in only ▾]
  clock      Clock and hints                      Large · Center    ›
  gauge      System status                        4 shown           ›
  file-image Backdrop                             Blur · 70% brightness ›
```

Keep Lock and Login scope explicit. Show “Applies on next lock” only for lock edits. Keep login deployment status and action with Login. Offer aspect ratios, simulated failure, battery and external-display scenarios with the preview tools. Keep the most important privacy choices visible. Summarize other groups from supported values and expand on search, validation failure or a contextual link. Avoid duplicating editors between a summary and its contents.

### Network: separate identity, state and action

```text
ethernet-port  Ethernet
  Dock LAN                       Cable connected       [Disconnect]
  DNS in use                     192.0.2.1
  DNS settings                   Automatic                        ›

shield  VPN
  Office                         Disconnected             [Connect]
  NordVPN                        Connecting…              [pending]
```

Use available observations only. Keep provider-specific destination selection and errors with that provider. If an interface name repeats “Ethernet”, omit the duplicate. Keep the Wi-Fi link as related navigation outside the wired actions. Preserve the VPN shortcut and the difference between current DNS and a saved change awaiting reconnect.

## Copy to change first

The [preference editor](../linux/config/quickshell/PreferenceEditor.qml#L289) renders the first available problem, dependency or help string. [Registry help](../linux/config/quickshell/SettingsRegistry.js) also supplies accessible descriptions. Split essential consequences from optional explanations so an error cannot displace a safety warning. Keep accessible descriptions specific to each control.

| Current | Proposed visible copy or treatment |
| --- | --- |
| “Defer locking during microphone use” followed by “Postpone automatic locking while an app uses the microphone.” | Group **Postpone automatic locking**. Rows **While fullscreen**, **While the microphone is in use**, **While the camera is in use**. No second sentence. |
| “Pointer sensitivity and acceleration apply to both mouse and trackpad. Scrolling and tap settings are configured separately.” | Heading **Pointer speed & acceleration** · **Mouse and trackpad**. Show only applicable devices. Separate scrolling rows already explain the rest. |
| “Open Blueman for additional adapter and service controls.” + “Advanced Bluetooth settings…” | One command: **Open Blueman…** with **Adapters & services** as its group. |
| “Notify once at each level while discharging. Set percentages from highest to lowest.” | **One alert per level while discharging.** Keep descending order visible in the values; show the precise ordering constraint beside an invalid edit. |
| “Save a named JSON file, such as Work.json. Profiles include settings with defaults for this session, including unchanged values.” | **Includes unchanged settings with defaults for this session.** Put JSON and the example filename in the save dialog. |
| Large prompt help includes restart and shutdown keyboard instructions. | **Larger password field, hints and power confirmation.** Put the shortcuts and confirmation steps in the power interaction or keyboard help. |
| X11 lock introduction explains accelerated Daylight playback before the sample. | **Applies on next lock.** At accelerated playback: **Starts after 1 min on AC power. Only the landscape speeds up.** |
| “For systemd user services after the user manager restarts. Store only non-secret values here. Desktop variables also apply to new interactive zsh shells and the next i3 or Hyprland login.” | **Never enter secrets.** Under scope: **User services: after user manager restart.** When enabled: **Also applies to new interactive zsh shells and your next desktop login.** |
| “2026-01-15 12:30 · 1 updates found” | **1 update available** with **Checked 15 Jan, 12:30** secondary. Handle zero, one, many, stale results and never checked separately. |

## Page-by-page review

### System

| Page | Specific change |
| --- | --- |
| Overview | Keep host, OS and capacity tracks. Put freshness alongside refresh. Group missing optional readings after actual measurements; preserve explicit unavailable states. Keep Copy report distinct from Refresh. |
| Modified settings | Show counts by destination above reset previews. Use aligned **Current → Default** columns with one heading instead of repeating “(default)”. Keep the scope and count on the confirmation. Leave profiles reachable when nothing changed. |
| Power & battery | Lead with `60% · Discharging · ~2 h left`. Keep health visible; group Wh, W and charger details together. Under Battery warnings use Low, Critical, Urgent, Final with inline switches and percentages. Four similar battery icons add little. |
| Storage | Lead with space free, mount point and track. Move filesystem type to secondary detail. Use `usb` for removable drives, `hard-drive` for capacity. Keep mount paths selectable and the immediate effect of enabling automount visible. |
| Diagnostics | Convert repeated Open buttons to navigable rows with trailing chevrons, named destinations and aligned status. Keep Copy diagnostic report labeled. Show the first actionable failure prominently without reordering rows during refresh. |
| Date & time | Align System, Home and Away with local time and day offsets. Replace the button-like Current indicator with a static state. Keep **Switch** explicit and put the all-users/authentication note by system changes. |
| Users | Lead with name and login. Move “Wheel member” into account details; do not infer administrator rights. Label the terminal handoff **Change password in terminal…**. Keep fingerprint progress and retry near the selected finger. |
| Updates | Distinguish rereading cached results from running a new check. Make **Check for updates** prominent, retain **Review full upgrade in terminal**, and summarize long package lists by count. Keep AUR separate. |
| Firmware | Use device name and current → available versions as the scan line. Put long release notes under details. Keep power requirements, restart consequences, install confirmation and failure recovery visible before proceeding. |

### Connectivity and hardware

| Page | Specific change |
| --- | --- |
| Wi-Fi | Separate radio state, connected network, nearby and saved networks. Reuse signal icons; keep security and saved state readable. Pair suggestions with their existing tuning disclosure and show “Switching requires confirmation” by the switch. |
| Network | Use the layout above. Show DNS and proxy scope beside the relevant editor; keep reconnect guidance visible when editing. Keep hidden and enterprise setup reachable from Wi-Fi. |
| Bluetooth | Give the radio one label. In Battery alerts use **Low battery** and **Threshold**, grouped together. Distinguish connected from selected audio output; preserve pairing and device handoff. |
| Displays | Keep the layout diagram, Identify and exact numeric inputs. Try **Layout & resolution** and **Brightness & color** at narrow widths; retain “night color” in search. Show snap guidance during interaction, keep the 20-second rollback countdown and both actions visible. |
| Sound | Put “Moves running apps too” by the device selector. Show device, level and mute together. Use **No active audio streams** for the empty list. Keep individual routing, test controls and unavailable monitoring distinct. |
| Keyboard & pointer | Put keyboard repeat and its test field before remapping service diagnostics. Keep remapping directly reachable. Show pointer guidance only with supported pointer controls; omit the shared-device explanation when no device exists. |
| Gamepads | Distinguish missing service from no controller. Lead connected rows with name, connection and battery when known. Use axis position and button highlights during the opt-in test; keep raw ranges in details. |

### Personalization and preferences

| Page | Specific change |
| --- | --- |
| Appearance | Keep the labeled theme samples. Attach compatibility to the affected font/icon controls and sign-in timing to cursor/border changes. The global paragraph currently precedes even a single cursor choice. |
| Desktop & bar | Let the two labeled bar samples serve as the density choice with a selection mark and keyboard support. Rename **Hover close grace period** to **Close delay** under hover previews. Keep the clipboard password and immediate deletion warnings. |
| Wallpaper | Preserve Photos/Dynamic, the display target and the Saved/Preview distinction. Mirror the tile favorite control in the preview. Keep Apply, Undo and any replacement warning labeled. Show active schedule separately from a draft; put weather weighting and fallback beside the enabled rule. |
| Clock & weather | Keep the date and week sample. Use `cloud-sun` in navigation. Keep **Automatic (IP location)** explicit and show the fixed city only when relevant. Distinguish format from changing the system clock with a related link. |
| Default applications | Shorten sidebar label to **Default apps**. Replace one `box` card per role with a single list of role → chosen app. Use the app's own icon if available. Keep MIME details accessible on demand and preserve full search labels. |
| Startup applications | **Startup apps** in navigation. Keep **Next login · Running apps stay open** by the list. Show enabled count on the existing User services disclosure; distinguish unavailable apps from disabled ones. |
| Notifications | Keep the closed summaries. Add lock visibility to Privacy & history where space permits; “7 days” only describes retention. Keep DND distinct from sound mute and show expiry when temporary. |
| Privacy | Use the capture layout above. Make the screen monitoring caveat part of the screen row and the erase consequence part of retention. |
| Environment | Use persistent **Name** and **Value** labels so scope remains clear after typing. Keep Save near the inputs. Replace repeated **Edit NAME** buttons with selectable variable names and one edit action per row. Avoid exposing values in summaries. |
| Lock screen | Use the preview layout above. Explain exactly which personal details are hidden and how unknown outputs are treated beside the privacy rule. Keep notification counts and capture indicators distinct. |
| Idle & locking | Turn the existing arrow sentence into a compact sequence using `sun-dim`, `lock`, `monitor-off` and times. Show elapsed time from inactivity, sort by configured delay, handle ties and omit disabled steps. At narrow widths let the editor rows carry the sequence if it would wrap. |

## Follow-up findings

- **Search:** registry probes returned no results for `dark mode`, `default browser`, `trackpad speed`, `wifi password`, `mute notifications`, `turn off screen` and `bluetooth battery`. `restart` matched Large password prompt through incidental help. Fourteen sidebar keys had no keyed result under their own section, even with the full schema. Check tab ownership separately: `monitors` and `display` have different keys. Add explicit task terms and supported anchors before trimming searchable help. Keep sensitive values out of the index.
- **Selection:** default token contrast against `controlSurface` was 12.56:1 dark / 13.04:1 light for primary text and 7.78:1 / 5.50:1 for secondary text. The selected fill was 1.57:1 / 1.13:1. Try a persistent rail marker alongside independent focus. These are comparisons of token pairs, not a conformance audit.
- **Feedback:** the fixture showed “OLED protection saved” on Idle & locking after leaving Lock screen. Separate the lifetime of the message from the guarded Undo stack. Test navigation during a pending write as well as after completion.
- **Scale:** preserve Wi-Fi's stable network identities and Notifications' explicit sort order when reusing list patterns. Test additions and removals during edits, filtering and keyboard navigation.

## Implementation and verification

The reusable rules live in [DESIGN.md](../linux/config/quickshell/DESIGN.md#information-hierarchy-and-icons). This roadmap records the proposed migration. Use the [review checklist](../linux/config/quickshell/DESIGN.md#settings-review-checklist) at each step.

1. **Navigation and search:** change [registry](../linux/config/quickshell/SettingsRegistry.js) icon mappings and add a uniqueness check alongside asset existence. Test the queries above and preserve exact routes and useful aliases before shortening labels and helper lines. In [search](../linux/config/quickshell/SettingsSearch.qml#L131), retain the bold hit and secondary page name; try the destination icon only for cross-page results.
2. **Shared layout:** coordinate [DesktopPage](../linux/config/quickshell/DesktopPage.qml#L60) status with [SystemSettings](../linux/config/quickshell/SystemSettings.qml). Keep errors near the failed action and pending state visible. Reuse `SettingsSection` summaries and dividers. Preserve one continuous scroll area and stable focus. Avoid collapsing primary actions to meet a height target.
3. **Test the larger changes:** compare Privacy, Lock screen and Network against fresh baseline fixtures at both sizes. Ask someone to locate the capture limitation, predict which display shows personal details, tell whether Ethernet is connected and change the lock delay without changing the lock appearance. Record wrong destinations, scrolls and whether they can explain the result before committing.
4. **Roll out in batches:** finish Environment and Keyboard & pointer first. Then cover frequent device and notification tasks, visual personalization and idle timing, management lists, and finally the remaining status and utility pages. Use the page inventory above. Revisit the pilots after shared controls change.
5. **Evaluate custom previews:** start with idle timing, notification placement and unlock display selection. Compare task accuracy against a concise labeled control. Retain graphics that clarify the outcome without adding a mandatory gesture or another editor.

For implementation, rerun the visual matrix and inspect the relevant states with long labels, zoom, compact spacing, keyboard-only navigation, mixed availability, pending work and errors. Verify focus after disclosure, Back, Escape, search and deep links. Check accessible names without icons or color. Test both live sessions separately before claiming journey verification.

Preserve the [journey contracts](../linux/config/quickshell/JOURNEYS.md): BAR-01 and SYSTEM-01 for entry; NETWORK-01/02, VPN-01, BLUETOOTH-01/02, SOUND-01/02, MEDIA-01 and DEVICE-01 for target identity; PRIVACY-01, NOTIFICATIONS-01/02/03, POWER-01, DISPLAY-01 and IDLE-01 for state and recovery; TODAY-01, TIME-01, SESSION-01 and WALLPAPER-01 for contextual handoffs. No journey status changed in this review.

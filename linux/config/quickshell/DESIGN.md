# Quickshell design system

The existing shell is the visual reference: a quiet, compact monospace bar;
rounded translucent panels; opaque inset cards; Lucide line icons; neutral
controls with restrained blue selection. This system gives that appearance a
shared implementation and vocabulary.

## Sources of truth

| File | Responsibility |
| --- | --- |
| `DesignTokens.js` | Light/dark palettes, typography, shared geometry, density and basic motion |
| `Bar.qml` | Binds the palette to the current theme and exposes typed colors and typography through `controller` |
| `PanelSurface.qml` | Shared panel/OSD background, outline and corner radius |
| `PanelTrigger.qml` | Status icon hit area and feedback until the panel takes over |
| `QuickAction.qml` | Panel toggle, choice or immediate command |
| `LevelSlider.qml` / `LevelTrack.qml` | Continuous editor and shared track/thumb appearance |
| `SettingsSection.qml` | Settings card, subsection heading, divider and optional disclosure |
| `HeaderSettingsButton.qml` | Header settings action, tooltip, focus and optional destination menu |
| `LucideIcon.qml` | Shared SVG icon rendering |
| `AGENTS.md` | Interaction, accessibility, state and engineering requirements |

Import static tokens with `import "DesignTokens.js" as Design`. Read colors from
the supplied controller so theme changes remain reactive. Tokens use logical
pixels; motion uses milliseconds. Specialized layout and animation choreography
remain in their owning components. Do not promote every number into a token.

## Color

Colors retain the existing values. Qt's eight-digit notation is **#AARRGGBB**;
the base background has approximately 85% opacity.

| Controller token | Dark | Light | Meaning |
| --- | --- | --- | --- |
| `controlBackground` | `#D9171A20` | `#D9F8F9FB` | Panel and OSD base |
| `controlSurface` | `#2B303A` | `#E8EBEF` | Cards, notifications and inset surfaces |
| `controlBorder` | `#3A424E` | `#D8DDE4` | Panel outline |
| `controlSurfaceBorder` | `#33404D` | `#D7DCE3` | Card outlines and dividers |
| `controlPrimaryText` | `#F8F9FB` | `#20242A` | Main labels and values |
| `controlSecondaryText` | `#C0C7D2` | `#555E69` | Supporting text and intentional muted states |
| `controlHover` | `#38404C` | `#DCE1E8` | Ordinary neutral hover |
| `controlActive` | `#384F6B` | `#C9E1F7` | Selected/enabled background |
| `controlActiveHover` | `#314668` | `#D7EAFD` | Pointer over a selected control |
| `controlActivePressed` | `#23344F` | `#E9F4FF` | Selected control held down |
| `controlPressed` | `#202632` | `#D0D8E2` | Neutral control held down |
| `controlActiveIcon` | `#99BDE4` | `#356993` | Active icon, focus and section identity |
| `controlSliderFill` | `#DDE1E7` | `#477AA8` | Level fill |
| `controlSliderTrack` | `#20242C` | `#D4D9E0` | Level track |
| `controlWarningText` | `#F0C674` | `#805500` | Actual warning |
| `controlDownloadIcon` | `#83E6B2` | `#167044` | Download direction, with a label/icon |
| `controlUploadIcon` | `#D6B4FF` | `#7442AD` | Upload direction, with a label/icon |

The bar also retains its fixed `foreground` (`#F3F4F5`), `muted` (`#A9ADB4`)
and `urgent` (`#DA4939`) colors. Use contextual control colors for panel text.
Muting and DND are intentional states, not errors. Important state differences
need text, icon or shape as well as color. Keep the existing dark scrim over
media artwork rather than relying on the panel palette for contrast there.

## Typography and icons

Use `controller.fontFamily` (`Hack Nerd Font Mono`) and the semantic size tokens:

| Token | Size | Use |
| --- | --- | --- |
| `Design.typography.metadata` | 10 | Timestamps and compact metadata |
| `Design.typography.caption` | 11 | Supporting text, tooltips, OSD values |
| `Design.typography.body` | 12 | Ordinary panel content, notification titles |
| `Design.typography.section` | 14 | Settings subsection headings, usually bold |
| `Design.typography.heading` | 16 | Panel headings |

The bar uses `controller.barFontSize`: 18 comfortable, 16 compact. Its height is
40 comfortable, 34 compact. Density currently changes those bar metrics; it
does not globally shrink panel text or hit targets.

Use `LucideIcon` and `controller.icon(name)`. Header icons are 16px; settings
section icons are 20px. Keep specialized bar and OSD icon sizes appropriate to
their existing layouts. Use plain text for untrusted labels; wrap meaningful
content and expose truncated values through tooltips or accessible descriptions.

## Information hierarchy and icons

Start with the question a person came to answer. In the first usable view,
make the target, its current state and the primary action easy to find. Read
the screen once with the supporting copy covered. If the action or its target
is unclear, fix the label, grouping or layout first. Restore any guidance
needed to act safely.

| What needs explaining? | Representation |
| --- | --- |
| A preference | Name and current value or editor on one row. Keep an enabling switch and its dependent value together. |
| Comparable items such as apps or devices | One list with aligned identity, observed state and action. Use dividers within a group. Keep filters and Add above long lists. |
| Secondary choices | A disclosure with a useful summary, e.g. **Quiet hours · Weekdays 22:00–08:00**. Show a problem even when collapsed. |
| A spatial, visual or timing relationship | A bounded sample, diagram or timeline driven by the same values as the editor. Keep exact values and a keyboard path. Label sample, draft and applied states distinctly. |

Use the heading to supply shared context. Under **Postpone automatic locking**,
“While the camera is in use” needs no second explanation. Remove instructions
that repeat a control. Keep exceptions, privacy limits, destructive effects
and activation timing beside the relevant choice, visible before commitment
and during validation errors. Move implementation details to diagnostics.
At narrow widths stack content before reducing text size or hit targets.

### Icon decisions

- **Navigation:** use a stable, distinct silhouette for each destination that
  can appear without a label. Compare neighboring icons at actual size in the
  collapsed rail. Changing device state must not change a destination's identity.
- **Sections:** use one icon to identify the group. Leave ordinary fact and
  preference rows text-only unless the image conveys additional information.
- **State:** share meanings across the bar, panels and Settings. A signal glyph
  conveys strength; it cannot establish internet access. Pair ambiguous or
  consequential states with a short label. Distinguish off, unavailable,
  disconnected, pending and failed. Never infer success from missing data.
- **Actions:** an icon alone requires a familiar command and an obvious target.
  Supply a specific accessible name and a hint on hover and keyboard focus.
  Keep text for commitments, destructive actions and ambiguous scope. A chevron
  reveals or navigates; it must never commit a change.
- Check `../lucide/svg/` first. For a missing static glyph, prefer a matching
  licensed upstream asset. Draw a custom variant only if it communicates a
  distinction at the rendered size. Use a reactive preview for relationships
  that vary with settings. Keep one source of state and one accessible editor.
- Give selection a persistent cue such as a check, marker or thumb position
  that survives grayscale, hover and press. Draw keyboard focus independently.
  Use existing tokens and inspect both palettes before changing shared colors.

## Spacing, shape and hierarchy

- Spacing vocabulary: `tight` 4, `small` 8, `related` 10, `row` 12,
  `card` 14, `section` 16.
- Panel recipe: 12px screen/bar gap, 16px inner padding, 26px radius and 1px
  outline. The standard narrow panel width is 432px, constrained to the screen.
  Task-specific panels can be wider. Panels connected to a bar trigger start
  6px below the bar, retaining 12px of screen clearance. Use `BarMorph` and
  `MorphPopup` to share the outline across preview and pinned windows.
- Settings card recipe: 18px radius, 14px padding, 10px icon/heading gap,
  12px body spacing and approximately 16px between sections.
- Control radius: 8px; menus: 10px; tooltips: 7px. Preserve existing specialized
  controls where their geometry differs rather than forcing everything into a
  single shape.
- Header action targets: 32px with 16px icons. The shared settings gear keeps
  its existing transparent resting background, surface-colored hover, 8px
  radius and 2px keyboard-focus outline. Other header actions can use their
  established neutral 10px-radius surface.
- Usage metrics use slim 6px tracks. OSD levels use their existing 8px tracks.
  Circular icon wells use half their diameter as the radius.

Group related content inside one surface and divide rows sparingly. Avoid
decorative gradients, redundant nested cards and large dashboard tiles without
a functional purpose.

## Widget decision procedure

1. **What can I do here?** Give a command a verb and one compact target
   (Lock screen). Give a persistent toggle a stable name and a visible state
   (Keep awake · On). Use `QuickAction.showState` for the two-line version.
   Mark exclusive choices with a check and the radio role. Keep commands out
   of the toggle grid. Stack controls before labels lose meaning.
2. **What belongs together?** Put one task and its feedback on one surface.
   Use a smaller gap within a group than between groups. In a list of readings,
   align the values and units, keep labels secondary and make the current value
   easy to scan. Hide a missing measurement's fill; label an unavailable value.
3. **Can I drag it?** A passive meter has no thumb. A horizontal editor uses
   `LevelSlider` with an accessible name and an adjacent precise value. Keep
   range, device capture and commit policy at the call site. For a custom
   pointer gesture such as previewing brightness until release, `LevelTrack`
   supplies only the visual. Keep a 32px or larger input height around its
   6px track. Grow the painted thumb without changing the input geometry.
4. **What stays true while I interact?** Selection, pointer state and keyboard
   focus are independent. Use `Design.actionFill(controller, selected, hovered,
   pressed[, resting])` for themed button and row backgrounds. Press wins over
   hover within each selection state. Draw focus as a separate 2px outline.
   A quiet button may rest on `"transparent"`. Artwork controls use their
   scrim-specific contrast treatment. Show pending work separately from a press.
5. **What moves?** Keep hit areas, neighboring widgets and text stationary.
   For bar status icons, use `PanelTrigger` and bind `panelOpen` to the panel
   on this screen and trigger. Let the open morph paint its own capsule.
   Use the press/hover tokens (60/100ms) for short transitions, bypass motion
   when requested, and track a drag directly.

### Composing panels

- Size the panel to the visible content, up to the screen limit. Count the
  measured header, gaps, padding and visible rows. An empty list needs one
  short status line. Check menus, pending operations and Undo when the panel
  shrinks. Keep a stable target under the pointer during live updates.
- Keep `PanelHeader` outside scrolling content. Give it a title, optional
  status and contextual actions. Use its close target for focus recovery
  when a device disappears. Reserve space for every visible header row.
- Put panel-wide actions such as Add in the header and per-device actions
  beside the device. Give icon buttons a specific accessible name and hint.
  Keep destructive actions separate from routine actions and preserve their
  confirmation steps. Keep toggles and sliders at their normal target size.
- Start with one row per item: icon, name, status and primary action. Wrap
  status or actions when they no longer fit. Keep extra controls in the
  existing disclosure. Avoid repeating a device type in a separate heading
  when the row already identifies it.
- Lead with the active device or current reading. Use `PanelSection` for
  related controls and `SectionHeading` for a named group. Keep alternatives
  in quieter rows. Group streams by the actual device identifier, even when
  two devices have the same display name.
- Use `SegmentedChoice` for a short list of mutually exclusive values.
  Bind selection to the confirmed value. Keep the same buttons when stacking
  them at narrow widths so keyboard focus survives a resize.
- Pass fractions to `UsageMeter`, including an optional limit. Pass `NaN`
  when the reading is unknown. Keep zero visible and label stale readings.

### Verification

`tests/widget-design.test.cjs` runs in the Node CI suite. It checks the six
selection/pointer combinations and flags common source patterns in shell and
plugin QML: duplicate sliders, literal font families, selection masking hover
and slider tracks used as button feedback. `tests/palette-contrast.test.cjs`
checks text (4.5:1) and active icons (3:1) on the opaque interaction surfaces
in both themes with sample accents. These checks cannot judge layout, artwork
contrast or native window behavior.

Run `QT_QPA_PLATFORM=offscreen /usr/lib/qt6/bin/qmltestrunner -input linux/config/quickshell/tests/tst_WidgetDesign.qml`
for pointer, Tab, disabled, slider and trigger behavior. Review new widgets
at narrow and normal widths, with selection and focus together, on both themes.
Check that pressing and canceling causes no layout jump or unintended action.

Run `node linux/config/quickshell/tests/visual/panels.cjs NEW_DIRECTORY`
for synthetic light/dark panel captures. Inspect connected, empty and failure
states at 300px and the normal width. For layout changes add a behavioral
check for the affected row, header action or content bounds. Confirm that
keyboard focus, long names and live state changes survive the compact layout.
Supply a previous capture directory as a second argument to compare PNGs
on the same machine. The software
renderer exercises the artwork fallback. Verify GPU masking, native focus
and monitor placement separately.

## Surface recipes

Follow [the daily journeys](JOURNEYS.md) for entry points, in-panel tasks,
failure recovery and optional Settings destinations. VPN has a dedicated shield
beside Network. Show provider and tunnel status in its panel; the shield itself
does not assert that traffic is protected.

### Bar and modules

Workspaces left, time/date centered, compact status and actions right. Each
permanent module must earn its space with frequent use or meaningful status.
Show detail and everyday actions in panels; send configuration to System
Settings. Module state comes from shared services, not parallel polling.

Hover previews do not steal focus. The bar stays non-focusable. Allow the
existing screen-local gap-crossing grace period; pinning enables deliberate
keyboard interaction. Opening a panel closes its siblings on that screen.

### Panels

Use `PanelSurface` for the base. Place the title and header actions above the
content; keep a continuous bounded scroll area for long content. Settings
access belongs in the header. Keep pending state and errors beside the action.
Pinned panels support Close, Escape and outside-click dismissal.

```qml
import QtQuick
import "DesignTokens.js" as Design

Item {
  id: view
  required property var controller

  PanelSurface {
    anchors.fill: parent
    controller: view.controller
  }

  Text {
    anchors.left: parent.left
    anchors.top: parent.top
    anchors.margins: Design.panel.padding
    text: "Panel title"
    color: view.controller.controlPrimaryText
    font.family: view.controller.fontFamily
    font.pixelSize: Design.typography.heading
    textFormat: Text.PlainText
  }
}
```

`PanelSurface` owns only appearance. The parent still owns size, anchors,
focus, scrolling and lifecycle. It is used by the control, connectivity, audio,
today, review and notification panels, as well as system OSDs.

### Settings decision procedure

Apply these steps in order for each added or changed setting. Resolve conflicts
in favor of supported behavior, truthful state and keyboard access.

1. **Name the task.** Complete “I want to ___” in everyday language. Find the
   existing page that owns the result. Keep one editor per preference; link to
   it from related pages. Preserve route keys, anchors and contextual shortcuts.
2. **Place it.** Scan these groups in order. Within each group prefer the order
   below. Classify new pages by what the user controls, not by backend service.
   - System: Overview, Power & battery, Storage (capacity and mounted drives).
   - Connectivity: Wi-Fi, Bluetooth (finding and connecting devices).
   - Hardware: Displays, Sound, Keyboard & pointer (how devices operate).
   - Personalization: Desktop & bar, Wallpaper, Clock & weather.
   - Preferences: Notifications, Lock screen (appearance), Idle & locking (timing).
3. **Order the page.** Show current state and the primary action first, then
   everyday choices, exceptions, advanced diagnostics and related links.
   A user with many saved items must still find Add or Configure before the list.
   Never require opening Advanced for a task named by the page or tab.
4. **Choose the representation.** For facts, use a secondary label and a
   selectable primary value in aligned columns; stack when narrow. Combine
   related details, omit repeated facts and reserve icons for groups. For
   capacity show used/total, units and a thin track only for valid measurements.
   For appearance show a bounded preview of the selected result; distinguish
   a sample, a saved choice and the currently applied state.
5. **Choose the editor.** Boolean → switch; finite choices → named options;
   duration → human units, exact custom values and Never only when supported;
   continuous adjustment → slider with precise value; file → path and picker.
   Pair dependent editors with their switch. Disable or hide irrelevant fields
   without clearing them. Preserve backend units, validation and explicit Apply.
6. **Edit the copy.** Use sentence case, specific nouns and short action verbs.
   State consequences before an action. Keep implementation details in hints
   or diagnostics. Summarize collapsed choices with actual values. Put feedback
   by the affected control; avoid inserting a pending card above the reader.
7. **Check the result.** At default and minimum size, locate the task from
   Overview and its shortcut, read the current value, reach the editor by
   keyboard, and return without changing state. Check long values, empty lists,
   missing capabilities, disabled dependencies, pending and failed actions.
   Verify light/dark and X11/Wayland independently per `AGENTS.md`. Use fixtures
   for changes with side effects. Record checks run and gaps; never infer a
   rendering pass from lint or a mock. Commit independently reviewable changes
   separately, with the tests for each behavior in the same commit.

### Settings review checklist

Apply these checks to the changed task and adjacent entry points. Record
what was exercised and what remains unverified. The patterns above are design
requirements; existing pages may still need migration.

- **Find it.** Try the visible label and an everyday phrase in global and
  page search. Preserve useful synonyms when shortening copy: registry help
  also feeds search. Prefer direct labels and intentional aliases over incidental
  prose. Check the correct tab, disclosure, scroll position and focused editor.
  Keep exact routes separate from suggestions. Add registry tests for changed
  search terms, destinations and icon assets.
- **Read it.** At default and minimum size, check the first view and first
  scroll boundary with long values, zoom and compact spacing. Verify that
  the current value is distinguishable from the action, focus from selection,
  and disabled from unavailable. Check icons without color and with the rail
  collapsed. Check accessible names, descriptions and keyboard hints.
- **Act and recover.** Scope progress, failure and retry to the attempted
  action. Describe what is pending. Distinguish saved from applied, including
  next-login or restart effects. Confirm against observed state. Clear stale
  success copy on navigation while keeping valid undo history accessible.
  Check that competing feedback cannot obscure Apply, Revert or a warning.
- **Revisit.** Exercise empty and long lists, refresh, target removal, failed
  changes, Escape and Back. Retain surviving focus and drafts. Opening a page,
  revealing a result or inspecting a sample must not execute the action.
- **Show evidence.** Use behavioral tests for routing, identity and recovery.
  Compare rendered fixtures for layout, icon recognition and hierarchy. Follow
  the visual workflow below and the live journey requirements in `AGENTS.md`.
  A passing fixture cannot establish native behavior or screen-reader usability.

### Settings visual regression workflow

Store reading positions per history entry, not per page. Restore only on back or
forward; a fresh shortcut, search or manual scroll takes priority. Reveal keyboard
focus with the smallest scroll needed. Use a temporary outline for search hits.
Keep units attached to numeric editors. Only offer Undo for a confirmed,
reversible preference while its saved value still matches the last edit.
Previews must not apply choices; name the explicit action that commits them.
Group modified settings by the page users see, not the storage key prefix.
Only show supported fields with explicit schema defaults. Confirm the listed
changes as one guarded patch and undo them together. Invalidate confirmation
when the preview changes.
Device tests are opt-in and scoped to the selected device. Stop on navigation,
mute or replacement. Never change volume, routing or mute state for a test.
Keep zoom and edit history local to Settings. A new edit clears redo. Profile
files contain only portable fields with defined defaults, never device IDs,
paths or location data. Preview imports against the active session before
applying the displayed differences as one undoable edit.

Run from the repo root on the base revision. Inspect the PNGs, then run the
second command on the change. Use new output directories outside the repo:

```sh
python linux/config/quickshell/tests/visual/settings_visual.py /tmp/opencode/settings-base
python linux/config/quickshell/tests/visual/settings_visual.py /tmp/opencode/settings-change --compare /tmp/opencode/settings-base
```

The comparison uses exact PNGs from the same render environment. It fails on
missing or changed images. The matrix exercises shared controls, errors, focus,
long values, empty state, bar and lock samples, and disclosure in both palettes
at compact and comfortable sizes. The session names describe fixture content;
these offscreen samples cannot validate native services or GPU blur.

Use `settings_pages.py` in the same directory with the same arguments for
full-window captures. The runner uses ImageMagick for a synthetic wallpaper,
inert Quickshell processes and schema defaults. It covers both display tabs,
X11 and Wayland, laptop and desktop fixtures, light and dark palettes, default
and minimum windows, and Overview loading and error states. It also exercises
back/forward restoration across a page unload at minimum size.
Use `--profile` for offscreen timing and peak child RSS. These are fixture
measurements, not native shell startup. The runner checks focusable controls
for horizontal overflow and overlapping siblings. Register page keys, search
terms and field groups in `SettingsRegistry.js`; keep types, ranges, validation
and reset values in `../system-settings/schema.json`.

For a full visual pass, open each page in sidebar order (including both display
tabs) on each available desktop. Check default and minimum sizes, both themes,
and keyboard access. Check the primary task, the first scroll boundary and any
expanded cards. Keep real device lists and personal images out of baselines.

### Settings sections

- Use `Design.settings.label` for setting names, `Design.typography.body` for
  supporting copy and editor values, and `Design.settings.control` for minimum
  control height. Keep measured widths in sync with the rendered font.
- Distinguish the primary action by weight and surface. Use explicit destructive
  verbs on confirmation buttons. Reserve warning styling for errors and data loss.
- A slider supplements exact entry. Show its range direction and value, commit
  on release, and never transfer a gesture to a replacement device.
- Search synonyms should jump to the owning editor. Keep navigation history
  within one window opening; revisiting a page must not replay an action.
- Disable dependent editors without overwriting saved values. Validate at the
  editor and again at the backend. Only offer reset for defined defaults and
  identify the value before the user activates it.
- Test appearance with synthetic state. Compare images at the same Qt version,
  fonts, scale and theme; inspect differences before accepting new baselines.

Use `SettingsSection` rather than recreating subsection cards. Supply
`controller`, `title` and `iconName`; place the controls in its default contents.
Keep labels and compact editors inline when they fit, stacking at narrow widths.
Use disclosure only for secondary material. Preserve focus and scroll position.

Use `SettingsButton`, `SettingsToggle`, `SettingsChoice`, `SettingsTextField` and
`SettingsHint` for settings controls, including embedded Wi-Fi and audio views.
Inputs and ordinary action targets are 36px high; header actions retain their
32px targets. Reserve tooltips for unlabeled controls and hidden or truncated
values. Offer them on hover and keyboard focus. Keep essential help inline
and never reveal password contents in a tooltip.

`SettingsGrid` lays out alternating label/editor pairs using their measured
widths and stacks the same items when space is tight. `SettingsScrollView`
resets on page entry and preserves the reading position across disclosures.
Show neutral pending text and warning-colored failures beside their controls;
section-wide preference failures appear once at the top of the relevant page.

### Notifications

The sender menu on single cards and groups offers temporary silence and a
link to the app's notification preferences. Temporary silence suppresses
both popups and sound while retaining history. Show active deadlines and
early unmute even when history is empty. Never restore an old preference
snapshot at expiry: evaluate current policy on each new delivery.

Toast width is at most 396px with 12px screen clearance. The extra animation
margin is not part of the card width. Cards use `controlSurface`, a
`controlSurfaceBorder` outline and 18px corners. Preserve the current hierarchy:
10px metadata, 12px title, 11px body/actions, plus app icon or image.

History lives inside a standard panel and retains its existing grouped-card
layout. Toasts and history share the palette and visual vocabulary while owning
their different grouping, expansion and dismissal behavior. Preserve hover
protection and sender deadlines. Sound, history and native delivery lifecycle
are separate from presentation; DND does not suppress system OSDs.
Titles, bodies and action labels use plain text in both views. Action rows wrap
within the card. Toast stacks scroll when their content exceeds the screen's
available height; never place actions beyond the reachable viewport.
Use `NotificationButton` for wrapping actions and explicit dismiss controls, with
neutral hover/pressed states and visible keyboard focus. Opening preserves
history; only dismissal removes a record. Unavailable activation uses an ordinary
cursor; pending activation shows feedback and blocks competing actions.
Anchor popup scrolling to a surviving record during arrivals, replacement,
expansion and removal. Clamp to bounds and relinquish the anchor on manual scroll.

The bell's hover preview stays non-focusable; its click still toggles DND.
The center's keyboard control promotes the preview to a pinned window, as do
keyboard/IPC open requests. Keep the preview snapshot until the pinned window
renders. Pinned history supports Tab, Close, Escape and outside-click dismissal;
hover exit never closes it. Release the grab before settings or external actions.
Failed app opening returns to the originating center, with the attempted record,
expanded group and reading offset restored. Cancel this return when the user
opens or closes another panel; late failures must not steal focus.
Clear all offers an eight-second Undo for the captured history snapshot. Undo
restores sanitized text/history only, never closed native actions, sounds or
popups; later arrivals are retained. Below 400px, a keyboard-accessible overflow
menu holds DND, sound, settings and Clear all, leaving the heading and Close/Pin
control usable.

### System OSDs

Use the panel base with the existing centered 216 × 172px recipe, 64px below the
bar, 22px padding, 66px icon well, 34px icon and 8px level track. Use an 11px
secondary-text value or label. Muted state uses a muted icon and explicit label.
Layout, reload, monitor and quiet hours messages use the labeled variant.
Announce DND changes only when the schedule turns it on or off. Manual toggles,
schedule edits and restoring preferences stay quiet.

## Motion and state

Panel/OSD entry uses `Design.motion.enter` (160ms), usually OutCubic; exit uses
`Design.motion.exit` (120ms), usually InCubic. Settings tooltips wait 500ms.
Keep animation cancellation and reversal in the owning component.

Fluid popouts should feel almost instant. Use `Design.motion.morphEnter`
(100ms) for opening and resizing, and `Design.motion.morphExit` (80ms) for
closing. Reveal content between 16% and 76% of the timeline with 3px of
vertical travel. Reverse from the current progress and scale the duration
by the distance remaining. Reduced motion skips the transition. Keep the
configured hover dismissal delay independent of these timings.

Each bar shares one native hover window between its `MorphPreview` items.
On a switch, carry over the current opening progress and move the existing
outline to the new trigger and body over 100ms. Retarget from the displayed
geometry on every interruption. Pinned windows retain their own focus grabs.

Notification motion is a separate recipe: current toast entry is 280ms,
dismissal translation 240ms with 180ms fade; history dismissal uses 260ms
translation and 200ms fade. Popup expansion uses 240ms geometry and a single
180ms card fade, with at most 100ms stagger. Center disclosures resize and rotate
their chevrons over 180ms. Critical notifications use a single 600ms tint pulse
plus a persistent text/icon indication, without shaking or rotating the card.
Do not add looping attention cues, spring overshoot or motion unrelated to a
state transition.
The notification-specific reduced-motion preference makes popup/history
transitions immediate, removes stagger delays and disables attention pulses.

Always distinguish enabled, disabled, disconnected, unavailable and pending.
Confirm success from backend state; preserve the user's selection on failure.
Use keyboard focus outlines, accessible action names and non-overlapping hit
areas. Hover must not be the only way to access essential information/actions.

## Extending and checking the system

1. Reuse a semantic color and existing component before adding a variant.
2. Add a token when a value is a shared design decision or a named surface
   recipe. Keep one-off geometry and behavior local.
3. Preserve the current look when refactoring: a changed token is an intentional
   visual change across all consumers. Update this document with that decision.
4. Check light/dark, comfortable/compact, narrow layouts and long labels. Check
   both i3/X11 and Hyprland/Wayland, multi-monitor placement, focus, Escape,
   hover-to-pin handoff and rapid animation reversal when relevant.
5. Run the checks in `AGENTS.md`. QML lint and Node tests do not validate visual
   rendering; inspect the existing shell after its live reload.

Adoption is deliberate: colors and bar density are centralized for all existing
controller consumers; panel bases, key headings, shared settings controls,
OSD geometry and toast geometry use the shared primitives/tokens. Specialized
rows, media layouts and notification choreography still contain local values.

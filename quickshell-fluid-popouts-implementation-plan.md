# Implementation brief — Quickshell fluid morphing popouts

## 1. Objective

Implement a reusable organic container-morphing effect for the existing Quickshell topbar popouts on Hyprland/Wayland and i3/X11. The popup extends upward and wraps around the icon that spawned it. Opening and closing should feel almost instantaneous, with just enough motion to show where the panel came from.

The trigger and expanded popup should look like **one continuous, deformable surface**, with a narrow neck and smooth, concave shoulders connecting the trigger to the much wider widget body.

References for the visual language: fluid popouts, organic shape morphing, metaball-inspired geometry, container transforms, and Dynamic Island-style transitions. Do not implement a literal fluid simulation.

### Scope and constraints

- Start with the Control Center opened by the sliders icon near the right edge of the topbar.
- Preserve the existing bar's position, height, icon sizes, spacing, theme, fonts, functionality and widget layout.
- Preserve the existing widget's final body dimensions and placement as far as possible.
- Preserve current hover activation, dismissal, click and keyboard semantics. Do not introduce new click-to-pin behavior.
- Generalize the effect so other eligible widgets (calendar, audio, notifications, etc.) can use it without implementing their own shape logic.
- Inspect the existing configuration first. The component names, APIs, dimensions and timing below are proposed starting points, not facts about the repository.

## 2. Visual specification and mockups

The following low-fidelity diagrams describe the intended silhouette. They are deliberately included as plain text so that the entire brief is portable and readable by a coding agent without external image assets. Lines indicate the **outer boundary**, not a separate border drawn between components. Diagrams are not to scale.

### 2.1. Before: detached popup

```text
  TOPBAR
  ───────────────────────────────────────────────────────
     ○  ○  ○           14:07           WiFi  Vol  [≡]
  ───────────────────────────────────────────────────────
                                                    ↑
                                             trigger icon
                                       (visible gap)
                              ╭────────────────────────╮
                              │ Control Center       ⚙ │
                              │                        │
                              │ [Dark] [Awake] [Lock]  │
                              │                        │
                              │  Brightness            │
                              │  ━━━━━──────────────   │
                              │                        │
                              │  System                │
                              │  Battery               │
                              ╰────────────────────────╯
```

### 2.2. After: one connected silhouette, right-aligned Control Center

```text
  TOPBAR                                             ╭──╮
     ○  ○  ○           14:07           WiFi  Vol    │≡ │
                                                    │  │
                                                    │  ╰╮
                              ╭─────────────────────╯   │
                              │ Control Center        ⚙ │
                              │                         │
                              │ [Dark] [Awake] [Lock]   │
                              │                         │
                              │  Brightness             │
                              │  ━━━━━───────────────   │
                              │                         │
                              │  System                 │
                              │  Battery                │
                              │  Power: performance     │
                              ╰─────────────────────────╯
```

This is a single outer path. The icon stays in the same position it occupied before opening. The shape rises into the bar and fully encloses it. The narrow protrusion descends into the panel via smooth curved shoulders. There is no horizontal divider at the icon/neck junction and no gap above the panel.

The right edge of the example has limited room to expand outward, so its shoulder is shorter than the left shoulder. This asymmetry is intentional. The entire bar must not change color, move or widen.

### 2.3. Anatomy: centered trigger for clarity

```text
                          ╭──────╮
                          │  ≡   │  ← Trigger capsule
                          │      │
                          │      │  ← Neck
                    ╭─────╯      ╰─────╮
                    │                  │
          ╭─────────╯                  ╰─────────╮
          │                                      │
          │              Widget body             │
          │                                      │
          ╰──────────────────────────────────────╯
                       ↑              ↑
                  Concave shoulders on both sides
```

The ASCII steps approximate smooth curves: implement them as actual cubic Bézier curves, not as stepped corners. The shoulders should flow from the vertical neck into the horizontal top edge of the body with matching tangents where space allows.

Avoid this incorrect interpretation:

```text
                    ╭───╮
                    │ ≡ │
                    ╰───╯       WRONG: separate capsule
                       ▼        WRONG: triangular pointer
          ╭─────────────────────╮
          │    Popup widget     │
          ╰─────────────────────╯
```

Also avoid simply overlapping a rounded rectangle with a pill. Their intersections would have visible seams or abrupt changes of curvature.

### 2.4. Position-dependent alignment

```text
   LEFT-ALIGNED             CENTERED               RIGHT-ALIGNED

   ╭──╮                      ╭──╮                         ╭──╮
   │≡ │                      │≡ │                         │≡ │
  ╭╯  ╰────────╮       ╭─────╯  ╰─────╮       ╭───────────╯  ╰╮
  │            │       │              │       │              │
  │   Widget   │       │    Widget    │       │    Widget    │
  │            │       │              │       │              │
  ╰────────────╯       ╰──────────────╯       ╰──────────────╯
```

The neck follows the trigger; the body follows the existing popup alignment and available monitor area. Do not move the icon to center it above the popup.

## 3. Shape geometry

### 3.1. Four anatomical regions

1. **Trigger capsule:** leave 6px of visual padding around the sliders icon while retaining the existing 4px hit padding. Keep the icon center stationary. Use a rounded square with 10px corners that flows into the neck.
2. **Neck:** a narrow vertical extension approximately as wide as the capsule. It bridges the gap that previously separated the bar and the popup. It shares the same background fill and has no internal border.
3. **Concave shoulders:** curved transitions from the narrow neck to the wide body, independently adjustable on the left and right. They are the defining feature of the design.
4. **Popup body:** the existing rounded rectangular panel, with its existing internal padding, controls, typography, dimensions and theme.

### 3.2. Coordinate system

Compute all coordinates in one monitor-local or surface-local coordinate system. Derive the trigger bounds from the actual item, not hardcoded screen coordinates.

Define:

- `triggerRect`: mapped rectangle of the originating trigger.
- `nL, nR`: left and right extent of the trigger capsule / neck.
- `t`: top of the trigger capsule.
- `s`: y-coordinate at which the neck starts widening.
- `bL, bR`: target body left/right boundaries, clamped to the screen.
- `bT, bB`: target body top/bottom boundaries.
- `rC`: capsule corner radius.
- `rB`: body corner radius.
- `rSLeft, rSRight`: independently clamped shoulder transition distances.

Keep the visible icon center fixed. Use the existing popup placement logic to determine body position, then connect the top of that body to the actual trigger.

### 3.3. Path construction

Render **one closed, filled contour**, proceeding around its perimeter:

1. Start at the capsule's upper edge.
2. Round the upper-right capsule corner.
3. Descend the right side of the neck.
4. Widen outward through the right shoulder using a cubic Bézier segment.
5. Follow the body top edge, around its right-side corners and bottom edge.
6. Travel up the left body edge and around its upper-left corner.
7. Follow the leftward part of the body top edge toward the neck.
8. Use a concave cubic Bézier to curve into the left side of the neck.
9. Ascend the neck, round the upper-left capsule corner, and close the path.

The visual surface should have one consistent fill, and if the existing popup has an outline, one continuous outer stroke. Never stroke the internal junctions.

### 3.4. Bézier shoulder example

For the left shoulder traversed from neck to body top, use a cubic segment with endpoints and controls approximately like:

```text
P0 = (nL, s)                 // Descending vertically along the neck
P1 = (nL, s + kY)            // Continue in the vertical direction
P2 = (nL - kX, bT)           // Approach the body top horizontally
P3 = (nL - shoulderWidth, bT)
```

Choose positive, bounded control lengths and enforce `P2.x >= P3.x` for this orientation. Mirror the construction on the right. Adjust the shoulder width to fit the actual available distance between neck and target body edge.

For a right-aligned popup where the neck nearly touches the right body edge, smoothly transition the right shoulder directly into the body side rather than forcing a full-width horizontal shoulder. Similarly for left-aligned popouts.

Clamp radii and control points to the available geometry at every animation frame; handle zero-width or nearly zero-width shoulders gracefully. The path must not form loops, fold back on itself, or become self-intersecting.

Illustrative dimensions in logical pixels (adapt to actual theme / size):

| Property | Initial value |
| --- | --- |
| Capsule width | Icon width + 12px (30px comfortable, 28px compact) |
| Capsule radius | 10px |
| Shoulder transition distance | 25px, clamped independently |
| Body radius | Existing popup radius |
| Body width / height | Existing popup dimensions or measured implicit size |
| Connected panel body position | 6px below the bar, with 12px clearance at the screen edges |

## 4. Motion specification

### 4.1. Opening storyboard

```text
    0 ms              ~16 ms             ~50 ms               ~100 ms
    COLLAPSED         EMERGING           EXPANDING            EXPANDED

      ╭──╮              ╭──╮                   ╭──╮                  ╭──╮
      │≡ │              │≡ │                   │≡ │                  │≡ │
      ╰──╯              │  │                   │  │                  │  │
                      ╭─╯  │             ╭─────╯  │        ╭─────────╯  │
                      │    │             │        │        │ Control    │
                      ╰────╯             │  ░░░░  │        │ Center     │
                                         │  ░░░░  │        │ ━━━━━━━━   │
                                         ╰────────╯        │            │
                                                           │ ━━━━━━━━   │
                                                           ╰────────────╯

     Icon does not move; only the boundary deforms and content is revealed.
```

1. Pointer enters the trigger's hover region.
2. The originating icon acquires the same background fill as the popup, unless already styled that way.
3. The surface begins extending downwards from the capsule.
4. The emerging body widens and deepens toward the target dimensions; concave shoulders develop naturally.
5. Widget content fades/reveals within the expanding body.
6. The shape settles at its final bounds.

The entire transition must read as growth from the icon, not a detached popup sliding down.

### 4.2. Closing storyboard

```text
   Expanded                Retracting              Collapsed

            ╭──╮                 ╭──╮                 ╭──╮
            │≡ │                 │≡ │                 │≡ │
            │  │                 │  │                 ╰──╯
   ╭────────╯  │             ╭───╯  │
   │ content   │    →        │      │      →
   │ fades out │             ╰──────╯
   ╰───────────╯
```

Fade content away, retract the body and shoulders, collapse into the icon, and restore its normal idle background. Maintain continuity until the container has fully collapsed.

### 4.3. Timing and easing

| Parameter | Target |
| --- | ---: |
| Opening and resizing | 100 ms (`Design.motion.morphEnter`) |
| Closing | 80 ms (`Design.motion.morphExit`) |
| Content fade-in | 16–76 ms of opening |
| Content fade-out | About 19–67 ms of closing |
| Content initial translation | −3 px vertically |
| Hover exit grace period | Preserve `desktop.hoverCloseDelayMs` (600 ms default) |

Start the morph immediately. Run one linear clock and ease the geometry with cubic ease-out curves. Fade content from 16% to 76% of the same timeline and reverse it on close. Avoid springy overshoot, exaggerated bounces, wobble or repeated pulsing.

On reversal, multiply the full duration by the remaining fraction of the transition. Keep the hover grace period independent so the pointer can still cross into the panel.

## 5. Technical implementation

### 5.1. Inspect the repository first

Identify:

- Topbar window(s) and screen-specific instances.
- Trigger icon components and all hover-enabled popup types.
- Existing popup windows, anchoring and positioning functions.
- Input handling, focus, dismissal timers and click behavior.
- Theme/background/border/radius tokens.
- Existing reusable animation and popup abstractions.
- Quickshell and Qt versions; determine which shape, window, masking and animation APIs are available.
- Per-monitor scaling and coordinate mapping behavior.

Reuse existing abstractions. Do not restructure the entire shell before testing a minimal proof of concept.

### 5.2. Suggested architecture

```text
MorphingPopup.qml
    ├─ MorphingBackground.qml    # Shape path and geometry calculation
    ├─ Existing popup content   # Unchanged controls and data
    └─ PopupController          # Requested state, hover lifecycle, timer
```

These are proposed names, not existing files or APIs.

- **MorphingPopup** owns the connection to the trigger, placement, content and animation coordination.
- **MorphingBackground** computes and renders the single path, including curved shoulders.
- **PopupController** handles open/close requests, dismissal timing and interrupted transitions. Reuse the existing controller if one exists.

Illustrative component interface:

```qml
MorphingPopup {
    triggerItem: controlCenterButton
    expanded: popupController.controlCenterOpen

    preferredWidth: existingControlCenterWidth
    preferredHeight: controlCenterContent.implicitHeight

    neckPadding: 6
    shoulderRadius: 24
    bodyCornerRadius: existingPopupRadius

    content: ControlCenter {
        // Existing implementation; preserve functionality.
    }
}
```

Adapt the proposed API to the actual code. These are not built-in Quickshell properties.

### 5.3. Render using Qt Quick Shapes

Prefer a declarative `Shape` and a single `ShapePath`, using `PathLine`, `PathQuad` and `PathCubic` as needed. Qt Quick supports binding and animating the coordinates of the path elements.

```qml
import QtQuick
import QtQuick.Shapes

Shape {
    ShapePath {
        fillColor: popupBackgroundColor
        strokeColor: "transparent"

        // Bind startX/startY and each path segment's endpoints
        // and control points to the computed geometry.
        //
        // Use PathQuad or PathCubic for rounded capsule/body
        // corners and PathCubic for both concave shoulders.
        //
        // Return to the starting point to close the silhouette.
    }
}
```

Do not rely on drawing multiple intersecting rectangles with independent strokes. A real-time gooey/metaball shader is not needed for this deterministic effect. Evaluate alternatives only if the vector path approach is insufficient or incompatible with the installed Qt version.

### 5.4. Drive the geometry with normalized progress

Use one authoritative animation progress property (0 = collapsed, 1 = expanded) plus the requested target state.

Illustrative QML:

```qml
property bool expanded: false
property real expansionProgress: expanded ? 1.0 : 0.0

Behavior on expansionProgress {
    NumberAnimation {
        duration: expanded ? Design.motion.morphEnter : Design.motion.morphExit
        easing.type: Easing.Linear
    }
}
```

Bind geometry to the animated progress. Keep the capsule stationary, interpolate the body width, height and bounds from a degenerate shape below the capsule to the target body rectangle, and derive the shoulder control points from the interpolated bounds. Retain the same ordered path segment topology in both states; collapse unused segments to coincident points rather than swapping the path definition.

For intermediate geometry:

- Interpolate body bounds toward the expanded bounds, rather than scaling the whole shape around its center.
- Keep the neck aligned with the icon.
- Clamp corner radii and shoulder control distances to available width and height.
- Ensure all path coordinates stay valid and all transitions remain continuous.
- Recompute rather than hardcode final monitor coordinates.
- If geometry changes while open (e.g. widget content changes height), smoothly adapt the body bounds without moving the trigger.

If the target flips during an animation, continue from the current animated progress. Do not force progress to 0 or 1 before starting the reverse transition.

### 5.5. Render surface, layering and window reservation

Prefer a single transparent surface for the continuous silhouette when compatible with the existing bar architecture. Alternatively, use a coordinated transparent overlay surface that can overlap the topbar region and the existing popup body.

On X11, the window mask also clips drawing. Render the same outline behind the bar icon and in the popup, sharing the animation clock. Clip the popup at the bottom of the bar and keep the original trigger responsible for input.

If introducing an overlay `PanelWindow`:

- Use transparency from creation.
- Anchor it to the owning screen.
- Ensure the shape renders above the background and ordinary application windows, while the trigger foreground remains visible above the shape. If necessary, render its visual foreground in the overlay while preserving a single authoritative trigger interaction.
- Do not let a full-screen or tall overlay reserve desktop space. Preserve the original topbar's exclusive zone; expansion must overlay applications rather than move them.
- Ensure the compositor does not add a separate rectangular border/shadow around a transparent window. Any custom shadow should follow the shape.
- Verify that transparent regions do not intercept clicks or pointer events.

Quickshell exposes a `QsWindow.mask` property that takes a `Region` for click-through. Use appropriate combined regions for the trigger, neck, and body. A visual shape is not automatically an input mask. Where the available API cannot represent an arbitrary Bézier shape, approximate using a small number of rectangles/rounded regions while avoiding unnecessarily large invisible click-blocking surfaces.

Keep the mask updated during opening, closing, resizing and monitor changes. In the fully collapsed state, remove the unnecessary overlay input region or hide the overlay.

### 5.6. Separate content from background geometry

The popup's existing content must not scale or distort with the outer path. Keep it laid out at its intended dimensions, with its existing padding and spacing.

Animate its opacity and a small translation independently of the geometry. Reveal it only within the portion of the body that has opened.

Possible techniques:

- Animated rectangular content reveal region contained within the animated body.
- A version-compatible opacity/clipping mask aligned with the shape.
- Delay/layered reveal until the silhouette is large enough to contain the content.

In Qt Quick, rendering a `Shape` does not automatically clip its children to the curved path. Implement the visual reveal explicitly. Prevent invisible or not-yet-revealed controls from accepting pointer input.

### 5.7. Pointer handling and hover continuity

Treat the trigger, connecting neck, shoulders and visible body as **one logical hover region**.

```text
                 ╭──────╮
                 │  ≡   │ ← pointer begins here
                 │  ↓   │
   ╭─────────────╯  ↓   ╰╮
   │             ↙       │
   │         ↙           │
   │      [Control]      │
   │                     │
   ╰─────────────────────╯
```

- Hover enter on the trigger requests opening.
- Moving the pointer through the neck into the body must not close it.
- Entering or re-entering any connected part cancels pending dismissal.
- Leaving the entire connected region starts the existing or configured exit grace timer.
- When the timer expires, request closing if the pointer has not returned.
- Keep popup controls usable and preserve their current focus and dismissal behavior.
- Preserve existing click behavior; avoid arbitrarily inventing click-to-toggle or click-to-pin semantics.
- Retain equivalent keyboard behavior for existing keyboard-triggered widgets.

If the trigger and body live on different surfaces, coordinate their hover events with a shared controller and the grace timer, rather than independently opening and closing on each surface's enter/leave.

### 5.8. State model

```text
       hover enter
 COLLAPSED ──────────> EXPANDING ─────────> EXPANDED
      ^                    │                    │
      │                    │ leave + delay      │ leave + delay
      │                    v                    v
      └──── completed ─── COLLAPSING <──────────┘
                               │
                               └── hover enter → EXPANDING
```

Prefer deriving these visual states from the requested target and current normalized progress rather than storing multiple contradictory flags.

Close mid-expansion and reopen mid-collapse without jumps, lost hover, orphan surfaces or flicker. If switching between widgets, preserve the existing policy for whether popouts are mutually exclusive.

For a swipe between previews on one screen, keep the native hover window mapped. Transfer the current opening progress, trigger rectangle, body bounds and corner radius to the next panel. Interpolate to its geometry over the existing 100ms opening interval, revealing the new content during the move. A new hover redirects the outline from its current position immediately. Only the final dismissal collapses the panel. Keep the pinned window and its snapshot handoff separate.

## 6. Generalization and edge cases

- Control Center, calendar/weather, network, Bluetooth, audio, notification history and the microphone/webcam application lists use the shared morph. The clock and date share one outline. Audio follows the microphone when opened there and otherwise follows the volume icon.
- `BarMorph` paints behind the original bar widgets and clips the popup copy below the bar on both platforms. `MorphPopup` shares positioning and masking between hover and pinned windows. Automatic alerts, OSDs and ordinary tooltips retain their existing presentation.
- Keep the popup width, height, alignment, corner radius and shoulder parameters configurable.
- Handle left-, center- and right-aligned triggers without hardcoded special cases for one icon.
- Recompute screen-local geometry across per-monitor scaling, movement, reconfiguration and differing screen heights.
- Clamp the popup body inside the available monitor area and preserve the originating icon's position.
- For very tall content, retain the existing overflow/scrolling behavior and maximum height.
- Support content resizing while open, without snapping the neck or clipping the content.
- Preserve the existing reduced-motion setting if available; provide a non-animated state change that still produces the connected silhouette.

## 7. Performance considerations

- Avoid continuous animations, rendering updates or pointer polling while idle.
- Avoid recreating large windows on every animation frame.
- Use simple, deterministic vector geometry rather than per-frame CPU-based image processing.
- Keep the contour small and avoid unnecessary path complexity.
- Profile shape changes on the actual system; Qt Quick Shapes may re-triangulate geometry as control points change.
- Aim for smooth animation at the monitor refresh rate.

## 8. Implementation phases

1. Inspect the bar, trigger and popup architecture; identify reusable existing components and installed APIs.
2. Render a static, expanded Control Center with the connected contour. Validate the geometry, coordinate mapping, layering, fill, shadow and absence of seams.
3. Implement normalized geometry interpolation and reversible opening/closing transitions.
4. Integrate content reveal and ensure controls never appear outside the silhouette.
5. Integrate hover continuity, input masks, existing dismissal semantics and interrupted transitions.
6. Validate multi-monitor behavior, screen-edge constraints, scaling, resizing and performance.
7. Extract a reusable component and migrate the remaining eligible widgets.
8. Fine-tune the motion and curves on the actual desktop.

Do not proceed directly to broad widget migration until the static shape and a single animated Control Center work correctly.

## 9. Acceptance criteria

### Visual

- [ ] The originating icon and popup appear to share one continuous silhouette.
- [ ] The popup's boundary extends upward and completely wraps around the originating icon.
- [ ] The neck and concave shoulders have a smooth, organic shape.
- [ ] There are no gaps, seams, internal borders, sharp connectors or detached pointers.
- [ ] The icon stays stationary and legible throughout opening and closing.
- [ ] The rest of the topbar remains visually and functionally unchanged.
- [ ] The existing widget theme, dimensions, layout and padding are preserved.

### Animation

- [ ] The popup feels almost instantaneous, with a brief expansion from the icon and retraction into it.
- [ ] The outer path continuously deforms during opening and closing.
- [ ] Mid-animation reversals start from the current shape without a jump.
- [ ] Content is revealed naturally and never scales, spills outside the silhouette or flickers.
- [ ] No excessive bounce or overshoot.
- [ ] Changes to content size while open do not detach the neck.

### Interaction

- [ ] Hover activation and all existing controls remain functional.
- [ ] Crossing from trigger to neck and body does not prematurely dismiss the popup.
- [ ] Leaving the entire region dismisses it according to the current hover policy.
- [ ] Re-entry cancels dismissal.
- [ ] Transparent space does not unnecessarily intercept clicks.
- [ ] Opening the popup does not move or resize ordinary application windows.
- [ ] Existing click, focus, keyboard and dismissal semantics are preserved.

### Architecture and performance

- [ ] Shape and hover behavior are reusable across eligible widgets.
- [ ] No per-widget duplication of shape rendering code.
- [ ] Different body sizes, monitor positions, fractional scaling and edge alignments work.
- [ ] No runaway timers, stale input regions or persistent animation while idle.
- [ ] Existing unrelated bar functionality is unchanged.
- [ ] Verify the effect visually and interactively in i3/X11 and Hyprland/Wayland independently.

## 10. Implementation references

Consult the documentation corresponding to the installed versions, rather than assuming the exact version in these example URLs matches the project:

- Qt Quick Shapes (animated vector geometry): https://doc.qt.io/qt-6/qml-qtquick-shapes-shape.html
- ShapePath: https://doc.qt.io/qt-6/qml-qtquick-shapes-shapepath.html
- Quickshell PanelWindow: https://quickshell.org/docs/v0.3.2/types/Quickshell/PanelWindow/
- Quickshell QsWindow (transparency and input masks): https://quickshell.org/docs/v0.3.0/types/Quickshell/QsWindow/
- Quickshell Region: https://quickshell.org/docs/v0.3.2/types/Quickshell/Region/

## Final directive to the implementing agent

The defining characteristic is **not** that a popup slides down or increases in size. It is that its outer boundary extends into the topbar, encloses exactly the icon that spawned it, and stays physically connected to that icon through smooth concave curvature for the entire transition.

Prioritize the illusion of one deformable surface over a particular rendering technology. Preserve the existing shell; change the external geometry, animation, and only the necessary surface/input coordination.

The mockups are low fidelity. Preserve the short timings in section 4.3 and validate the result against the actual QML configuration.

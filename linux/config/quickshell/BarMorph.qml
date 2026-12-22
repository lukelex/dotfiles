pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "DesignTokens.js" as Design

// Both native windows share a single live surface. Moving it to the pinned
// window preserves the transition, scroll position and keyboard focus scope.
MorphingSurface {
  id: surface
  required property var host
  required property var previewWindow
  property var pinnedWindow: null
  property Item sourceItem: host.trigger
  property int bodyLeft: Math.max(0, host.panel.width - host.width - Design.panel.gap)
  readonly property int bodyTop: host.panel.height + 6
  readonly property var nativeWindow: Window.window
  readonly property bool overTrigger: triggerHover.hovered
  controller: host.controller
  reducedMotion: host.reducedMotion
  parent: pinnedWindow?.visible ? pinnedWindow.contentItem : previewWindow.contentItem

  // X11 can deliver a popup leave while applying the first input mask.
  // Check the bar again before an outstanding hover timer closes the panel.
  HoverHandler {
    id: triggerHover
    parent: surface.sourceItem
  }

  TransformWatcher {
    id: position
    a: surface.host.panel.contentItem
    b: surface.sourceItem
  }
  readonly property rect capsule: {
    void position.transform
    const item = sourceItem
    const h = Math.min(host.panel.height - 4, item.height + 12)
    return item.mapToItem(host.panel.contentItem,
      Qt.rect(-6, (item.height - h) / 2, item.width + 12, h))
  }
  // Bound the whole trip once. Resizing the native window on each frame
  // forces a new backing buffer, even though only the input mask changed.
  windowLeft: Math.floor(Math.min(bodyLeft, capsule.x, origin?.body.x ?? bodyLeft, origin?.trigger.x ?? capsule.x))
  width: Math.ceil(Math.max(bodyLeft + host.width, capsule.x + capsule.width,
    origin ? origin.body.x + origin.body.width : 0, origin ? origin.trigger.x + origin.trigger.width : 0)) - windowLeft
  height: bodyTop + Math.max(host.height, bodyHeight, origin?.body.height ?? 0)
  // Expanding the X11 bounding mask every frame halves the animation rate.
  // Restore precise hit testing on pointer entry and keep it until the next
  // opening, even if shrinking the mask generates a leave event.
  property bool pointerEntered: false
  onOpeningChanged: if (!opening) pointerEntered = false
  HoverHandler {
    id: popupHover
    onHoveredChanged: if (hovered && surface.opening) surface.pointerEntered = true
  }
  readonly property bool reserveBody: Qt.platform.pluginName === "xcb" && opening
    && !origin && !pointerEntered && !popupHover.hovered
  readonly property MorphingMask inputRegion: MorphingMask {
    frame: surface.reserveBody ? surface.frameAt(1) : surface.frame
    barBottom: surface.host.panel.height
    triggerBottom: barBottom
  }
  property real bodyHeight: host.height
  Behavior on bodyHeight {
    enabled: surface.host.visible && !surface.reducedMotion && surface.progress === 1
    NumberAnimation { duration: Design.motion.morphEnter; easing.type: Easing.OutCubic }
  }
  trigger: Qt.rect(capsule.x - windowLeft, capsule.y, capsule.width, capsule.height)
  body: Qt.rect(bodyLeft - windowLeft, bodyTop, host.width, bodyHeight)
  onCollapsed: previewWindow.visible = false

  // Keep the real bar widget above the outline, including live text, badges
  // and status colors. The mask starts at the same edge on both platforms.
  Loader {
    parent: surface.host.panel.contentItem
    active: surface.host.visible && !surface.fadingInto
    sourceComponent: surface.outline
    x: surface.windowLeft
    width: surface.width
    height: surface.height
    z: -1
  }
  // Wayland input regions don't clip drawing. Clip the popup's copy too.
  clipAbove: host.panel.height
}

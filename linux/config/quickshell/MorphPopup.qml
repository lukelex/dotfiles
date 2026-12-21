pragma ComponentBehavior: Bound

import Quickshell

PopupWindow {
  required property BarMorph surface
  anchor.window: surface?.host.panel ?? null
  anchor.adjustment: PopupAdjustment.None
  anchor.rect.x: surface?.windowLeft ?? 0
  anchor.rect.y: 0
  implicitWidth: surface?.width ?? 1
  implicitHeight: surface?.height ?? 1
  color: "transparent"
  surfaceFormat.opaque: false
  mask: surface?.inputRegion ?? null
}

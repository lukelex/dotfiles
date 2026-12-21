pragma ComponentBehavior: Bound

import Quickshell

// The original bar owns all input over the trigger, including right-click.
// Approximate the concave shoulders with short bands below the trigger.
Region {
  id: mask
  required property var frame
  required property real triggerBottom
  property int barBottom: 0
  readonly property bool clipsDrawing: barBottom > 0
  readonly property int start: Math.max(barBottom, Math.round(triggerBottom))
  readonly property int top: clipsDrawing ? Math.floor(frame.top - 0.5) : Math.round(frame.top)
  readonly property int bend: Math.max(start, Math.round(frame.top - frame.rise * 0.45))
  readonly property int lip: Math.max(start, Math.round(frame.top - frame.rise * 0.15))

  x: Math.floor(frame.left.edge)
  y: top
  width: Math.ceil(frame.right.edge) - x
  height: Math.ceil(frame.bottom) - y
  readonly property int allowance: clipsDrawing ? 2 : 0
  radius: Math.max(0, Math.round(frame.bottomRadius) - allowance)
  topLeftRadius: Math.max(0, Math.round(frame.left.turn - frame.left.edge) - allowance)
  topRightRadius: Math.max(0, Math.round(frame.right.edge - frame.right.turn) - allowance)

  Region {
    x: Math.floor(mask.frame.left.neck)
    y: mask.start
    width: Math.ceil(mask.frame.right.neck) - x
    height: Math.max(0, mask.top - y + (mask.clipsDrawing ? Math.ceil(mask.frame.drop) : 0))
  }
  // Qt/XCB treats a completely empty mask as an unmasked window. Before
  // the neck reaches the bar edge keep a single pixel at its destination.
  Region {
    x: Math.floor((mask.frame.left.neck + mask.frame.right.neck) / 2)
    y: mask.start
    width: 1
    height: mask.clipsDrawing ? 1 : 0
  }
  component Band: Region {
    required property real fraction
    x: Math.floor(mask.frame.left.neck + (mask.frame.left.join - mask.frame.left.neck) * fraction) - mask.allowance
    width: Math.ceil(mask.frame.right.neck + (mask.frame.right.join - mask.frame.right.neck) * fraction) + mask.allowance - x
  }
  // On X11 keep the mask just outside the antialiased shoulder.
  Band { fraction: mask.clipsDrawing ? 0.25 : 0; y: mask.start; height: mask.clipsDrawing ? mask.bend - y : 0 }
  Band { fraction: mask.clipsDrawing ? 0.55 : 0.2; y: mask.bend; height: mask.lip - y }
  Band { fraction: mask.clipsDrawing ? 1 : 0.55; y: mask.lip; height: Math.max(0, mask.top - y) }
  Region {
    intersection: Intersection.Subtract
    x: mask.x
    width: mask.width
    height: mask.start
  }
}

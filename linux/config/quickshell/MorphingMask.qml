pragma ComponentBehavior: Bound

import Quickshell
import "MorphGeometry.js" as Geometry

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
  // Picom blurs even transparent pixels inside the X11 mask. Trace the
  // six-pixel BarMorph gap one row at a time, allowing for the half stroke.
  component Band: Region {
    required property int index
    property real fraction: 0
    function boundary(side) {
      return mask.clipsDrawing ? Geometry.shoulderX(mask.frame, side, y + 0.5)
        : side.neck + (side.join - side.neck) * fraction
    }
    y: mask.start + index
    height: mask.clipsDrawing && y < mask.top ? 1 : 0
    x: height ? Math.floor(boundary(mask.frame.left) - (mask.clipsDrawing ? 0.5 : 0)) : 0
    width: height ? Math.ceil(boundary(mask.frame.right) + (mask.clipsDrawing ? 0.5 : 0)) - x : 0
  }
  Band { index: 0 }
  Band { index: 1 }
  Band { index: 2 }
  Band { index: 3 }
  Band { index: 4 }
  Band { index: 5 }
  Band { index: 0; fraction: 0.2; y: mask.bend; height: mask.clipsDrawing ? 0 : mask.lip - y }
  Band { index: 0; fraction: 0.55; y: mask.lip; height: mask.clipsDrawing ? 0 : Math.max(0, mask.top - y) }
  Region {
    intersection: Intersection.Subtract
    x: mask.x
    width: mask.width
    height: mask.start
  }
}

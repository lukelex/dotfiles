pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "DesignTokens.js" as Design

ShapePath {
  required property var hostSurface
  id: path
  readonly property var f: hostSurface.frame
  readonly property var l: f.left
  readonly property var r: f.right
  readonly property real bottom: f.bottom
  readonly property real radius: f.bottomRadius
  fillColor: hostSurface.controller.controlBackground
  strokeColor: hostSurface.controller.controlBorder
  strokeWidth: Design.stroke.outline
  joinStyle: ShapePath.RoundJoin
  startX: l.neck + f.cap
  startY: f.capTop
  PathLine { x: path.r.neck - path.f.cap; y: path.startY }
  PathCubic {
    control1X: path.r.neck - path.f.cap * 0.448; control1Y: path.startY
    control2X: path.r.neck; control2Y: path.startY + path.f.cap * 0.448
    x: path.r.neck; y: path.startY + path.f.cap
  }
  PathLine { x: path.r.neck; y: path.f.top - path.f.rise }
  PathCubic {
    control1X: path.r.neck; control1Y: path.f.top - path.f.rise * 0.45
    control2X: path.r.intoJoin; control2Y: path.f.top - path.r.aboveJoin
    x: path.r.join; y: path.f.top
  }
  PathLine { x: path.r.turn; y: path.f.top }
  PathCubic {
    control1X: path.r.outOfTurn; control1Y: path.f.top + path.r.belowTurn
    control2X: path.r.edge; control2Y: path.f.top + path.f.drop * 0.45
    x: path.r.edge; y: path.f.top + path.f.drop
  }
  PathLine { x: path.r.edge; y: path.bottom - path.radius }
  PathCubic {
    control1X: path.r.edge; control1Y: path.bottom - path.radius * 0.448
    control2X: path.r.edge - path.radius * 0.448; control2Y: path.bottom
    x: path.r.edge - path.radius; y: path.bottom
  }
  PathLine { x: path.l.edge + path.radius; y: path.bottom }
  PathCubic {
    control1X: path.l.edge + path.radius * 0.448; control1Y: path.bottom
    control2X: path.l.edge; control2Y: path.bottom - path.radius * 0.448
    x: path.l.edge; y: path.bottom - path.radius
  }
  PathLine { x: path.l.edge; y: path.f.top + path.f.drop }
  PathCubic {
    control1X: path.l.edge; control1Y: path.f.top + path.f.drop * 0.45
    control2X: path.l.outOfTurn; control2Y: path.f.top + path.l.belowTurn
    x: path.l.turn; y: path.f.top
  }
  PathLine { x: path.l.join; y: path.f.top }
  PathCubic {
    control1X: path.l.intoJoin; control1Y: path.f.top - path.l.aboveJoin
    control2X: path.l.neck; control2Y: path.f.top - path.f.rise * 0.45
    x: path.l.neck; y: path.f.top - path.f.rise
  }
  PathLine { x: path.l.neck; y: path.startY + path.f.cap }
  PathCubic {
    control1X: path.l.neck; control1Y: path.startY + path.f.cap * 0.448
    control2X: path.startX - path.f.cap * 0.552; control2Y: path.startY
    x: path.startX; y: path.startY
  }
}

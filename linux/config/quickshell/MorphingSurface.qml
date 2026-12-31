pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import "DesignTokens.js" as Design
import "MorphGeometry.js" as Geometry

FocusScope {
  id: surface

  required property var controller
  required property rect trigger
  required property rect body
  required property bool reducedMotion
  property real shoulderWidth: 25
  property real bodyRadius: Design.radius.panel
  property real capRadius: Design.radius.menu
  property real progress: 0
  readonly property bool opening: transition.running && transition.to === 1
  property int clipAbove: 0
  property int windowLeft: 0
  property real travel: 1
  property var origin: null
  readonly property rect currentTrigger: origin ? interpolate(origin.trigger, trigger) : trigger
  readonly property rect currentBody: origin ? interpolate(origin.body, body) : body
  readonly property real currentRadius: origin ? origin.radius + (bodyRadius - origin.radius) * travel : bodyRadius
  function frameAt(value) {
    return Geometry.frame(currentTrigger, currentBody, value, currentRadius, shoulderWidth, Design.stroke.outline, capRadius)
  }
  readonly property var frame: frameAt(progress)
  readonly property alias contentItem: layout
  signal collapsed()

  // Snapshots use screen-local x coordinates. The popup can move when a
  // wider panel takes over, or when a swipe reverses halfway through.
  function interpolate(from, to) {
    const left = from.x - windowLeft
    return Qt.rect(left + (to.x - left) * travel, from.y + (to.y - from.y) * travel,
      from.width + (to.width - from.width) * travel, from.height + (to.height - from.height) * travel)
  }

  // A second switch during a slide indicates a fast sweep.
  property int slideDuration: Design.motion.morphEnter
  property var outgoing: null
  property var fadingInto: null
  readonly property alias viewportItem: viewport

  function releaseOutgoing() {
    if (!outgoing) return
    const old = outgoing
    outgoing = null
    old.surface.fadingInto = null
    old.visible = false
  }

  function takeOver(previous) {
    if (reducedMotion || previous.progress === 0) return
    const absolute = r => Qt.rect(previous.windowLeft + r.x, r.y, r.width, r.height)
    slideDuration = previous.travel < 1 ? Math.round(Design.motion.morphEnter * 0.6) : Design.motion.morphEnter
    slide.stop()
    transition.stop()
    progress = previous.progress
    origin = { trigger: absolute(previous.currentTrigger), body: absolute(previous.currentBody), radius: previous.currentRadius }
    travel = 0
    slide.start()
  }

  NumberAnimation {
    id: slide
    target: surface
    property: "travel"
    to: 1
    duration: surface.slideDuration
    easing.type: Easing.OutCubic
    onFinished: {
      surface.releaseOutgoing()
      surface.origin = null
    }
  }

  function fadeInto(next, preview) {
    transition.stop()
    slide.stop()
    fadingInto = next
    next.outgoing = preview
  }

  function animate(open) {
    if (transition.running && transition.to === (open ? 1 : 0) && !reducedMotion) return
    transition.stop()
    const target = open ? 1 : 0
    if (reducedMotion || progress === target) {
      progress = target
      if (!open) collapsed()
      return
    }
    transition.to = target
    const duration = open ? Design.motion.morphEnter : Design.motion.morphExit
    transition.duration = Math.round(Math.abs(target - progress) * duration)
    transition.start()
  }

  function reset() {
    releaseOutgoing()
    transition.stop()
    slide.stop()
    origin = null
    travel = 1
    progress = 0
  }

  onReducedMotionChanged: {
    if (reducedMotion && slide.running) slide.complete()
    if (reducedMotion && transition.running) animate(transition.to === 1)
  }

  // Linear time lets geometry, clipping and content follow the same timeline
  // in either direction. Geometry.frame applies the individual easing curves.
  NumberAnimation {
    id: transition
    target: surface
    property: "progress"
    onFinished: if (to === 0) surface.collapsed()
  }

  // X11 also clips the drawing to the input mask. Its bar can render the
  // portion above the popup with exactly the same path and animation clock.
  // Keep the shadow inside the masked surface. Expanding the native
  // window mask for a blur would intercept clicks outside the panel.
  component Outline: Shape {
    preferredRendererType: Shape.CurveRenderer
    MorphContour {
      id: base
      hostSurface: surface
      // The bar and popup can have different backdrops. Keep their join
      // opaque, then restore the panel's translucency below the shoulders.
      fillGradient: LinearGradient {
        y1: surface.body.y
        y2: y1 + 24
        GradientStop { position: 0; color: Qt.alpha(base.fillColor, 1) }
        GradientStop { position: 1; color: base.fillColor }
      }
    }
    MorphContour {
      hostSurface: surface
      fillColor: "transparent"
      strokeWidth: 5
      strokeColor: Qt.rgba(0, 0, 0, 0.045 * surface.progress)
    }
    MorphContour {
      hostSurface: surface
      fillColor: "transparent"
      strokeWidth: 3
      strokeColor: Qt.rgba(0, 0, 0, 0.055 * surface.progress)
    }
  }

  readonly property Component outline: Outline {}
  Item {
    y: surface.clipAbove
    width: surface.width
    height: Math.max(0, surface.height - y)
    clip: y > 0
    Outline {
      y: -surface.clipAbove
      width: surface.width
      height: surface.height
    }
  }

  // Only the viewport changes size. Keep layout at its final coordinates,
  // inset the viewport past the rounded corners and clip pointer hits too.
  Item {
    id: viewport
    parent: surface.fadingInto?.viewportItem ?? surface
    z: surface.fadingInto ? -1 : 0
    opacity: surface.fadingInto ? 1 - Geometry.ramp(surface.fadingInto.travel, 0, 0.85) : 1
    readonly property real offsetX: surface.fadingInto ? surface.windowLeft - surface.fadingInto.windowLeft - parent.x : 0
    readonly property real offsetY: surface.fadingInto ? -parent.y : 0
    readonly property real inset: Math.ceil(Math.max(surface.frame.drop, surface.frame.bottomRadius) * 0.32) + 1
    x: surface.frame.left.edge + inset + offsetX
    y: surface.frame.top + inset + offsetY
    width: Math.max(0, surface.frame.right.edge - x + offsetX - inset)
    height: Math.max(0, surface.frame.bottom - y + offsetY - inset)
    clip: true
    Item {
      id: layout
      x: surface.body.x - viewport.x + viewport.offsetX
      y: surface.body.y - viewport.y + viewport.offsetY - 3 * (1 - opacity)
      width: surface.body.width
      height: surface.body.height
      opacity: Geometry.ramp(surface.progress, 0.16, 0.76) * Geometry.ramp(surface.travel, 0, 0.85)
    }
    // Disabling the layout itself would dim controls that style disabled
    // states, then flash them back to full brightness on the last frame.
    MouseArea {
      anchors.fill: parent
      visible: surface.progress < 1 || surface.travel < 0.85
      hoverEnabled: true
      acceptedButtons: Qt.AllButtons
      onWheel: event => { event.accepted = true }
    }
  }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "DesignTokens.js" as Design

// i3 manages normal Quickshell windows as borderless floats. Let it assign
// keyboard focus and restore the previous client on dismissal.
FloatingWindow {
  id: window
  required property var controller
  readonly property alias picker: content
  title: "Quickshell Application Picker"
  color: "transparent"
  surfaceFormat.opaque: false
  visible: false
  implicitWidth: content.preferredWidth
  implicitHeight: content.preferredHeight

  // Picom blurs the X11 bounding shape. The shelf is a vertically flipped
  // MorphingSurface, so its neck extends down from the search field.
  mask: Region {
    id: field
    readonly property var frame: content.shelfFrame
    readonly property int bottom: Math.ceil(content.y + content.surfaceHeight)
    readonly property int corner: Design.radius.panel - 2
    y: Math.floor(content.y)
    width: window.width
    height: (frame ? Math.ceil(content.y + content.header) : bottom) - y
    radius: corner
    bottomLeftRadius: frame ? Math.max(0, Math.round(frame.left.turn - frame.left.edge) - 2) : corner
    bottomRightRadius: bottomLeftRadius

    Region {
      id: shelf
      x: Math.floor(field.frame?.left.neck ?? 0)
      width: field.width - 2 * x
      y: field.y
      height: field.frame ? field.bottom - y : 0
      radius: field.corner
    }
    // Cut the concave shoulders out of a short strip at the join.
    Region {
      readonly property int reach: Math.ceil((field.frame?.left.neck ?? 0) - (field.frame?.left.join ?? 0))
      x: shelf.x - reach
      width: shelf.width + 2 * reach
      y: field.y + field.height
      height: field.frame ? Math.ceil(field.frame.rise) : 0
      Region {
        intersection: Intersection.Subtract
        x: 0
        y: field.y + field.height
        width: shelf.x
        height: Math.max(0, field.bottom - y)
        topRightRadius: Math.ceil(field.frame?.rise ?? 0)
      }
      Region {
        intersection: Intersection.Subtract
        x: shelf.x + shelf.width
        y: field.y + field.height
        width: shelf.x
        height: Math.max(0, field.bottom - y)
        topLeftRadius: Math.ceil(field.frame?.rise ?? 0)
      }
    }
  }

  // A shortcut grab can last until key release, even after the IPC request.
  // Give focus a chance to return without unmapping the animated surface.
  Timer {
    id: focusLoss
    interval: 380
    onTriggered: if (window.visible && !content.Window.active) content.requestClose()
  }

  ApplicationPicker {
    id: content
    controller: window.controller
    host: window
    Window.onActiveChanged: {
      if (window.visible && !Window.active) focusLoss.restart()
      else focusLoss.stop()
    }
  }
}

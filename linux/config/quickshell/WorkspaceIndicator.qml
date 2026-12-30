pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Loader {
  id: indicator
  required property var controller
  required property int number
  required property bool selected
  required property bool occupied
  required property color foreground
  required property int fontSize
  property bool urgent: false
  property int transitionTick: 0
  signal activated()

  readonly property string style: controller.preferences.value("desktop.workspaceIndicator", "pills")
  readonly property real slotWidth: style === "pills" ? width + Design.spacing.tight : 24
  readonly property color ink: urgent ? controller.urgent : selected ? controller.controlActiveIcon : foreground
  sourceComponent: style === "numbers" ? digits : style === "pills" || style === "dots" ? shape : arcade

  Component {
    id: arcade
    ArcadeIndicator {
      active: indicator.selected
      full: indicator.occupied
      foreground: indicator.foreground
      outline: indicator.urgent ? indicator.controller.urgent : foreground
      transitionTick: indicator.transitionTick
      onActivated: indicator.activated()
    }
  }

  Component {
    id: shape
    Rectangle {
      readonly property bool pill: indicator.style === "pills"
      width: pill ? Design.workspacePillSize * (indicator.selected ? 2 : 1) : (indicator.selected ? 12 : 8)
      height: pill ? Design.workspacePillSize : width
      radius: height / 2
      color: !pill ? (indicator.selected || indicator.occupied ? indicator.ink : "transparent")
        : indicator.selected ? indicator.controller.workspaceActive
        : indicator.urgent ? indicator.controller.urgent
        : indicator.occupied ? indicator.controller.controlActiveIcon : indicator.controller.controlSecondaryText
      border.color: indicator.ink
      border.width: pill ? 0 : 1
      opacity: indicator.selected || indicator.occupied || indicator.urgent ? 1 : pill ? 0.32 : 0.55
      Behavior on width {
        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
      }
    }
  }

  Rectangle {
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.verticalCenter
    anchors.topMargin: 10
    width: 4
    height: 2
    radius: 1
    visible: indicator.urgent
    color: indicator.controller.urgent
  }

  Component {
    id: digits
    Text {
      text: indicator.number
      font.family: indicator.controller.fontFamily
      font.pixelSize: indicator.fontSize
      font.bold: indicator.selected
      font.underline: indicator.occupied
      color: indicator.ink
      opacity: indicator.selected || indicator.occupied || indicator.urgent ? 1 : 0.65
    }
  }
}

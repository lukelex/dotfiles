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
  property bool hovered: false
  property string appIcon: ""
  property int transitionTick: 0
  signal activated()

  readonly property string style: controller.preferences.value("desktop.workspaceIndicator", "pills")
  readonly property real slotWidth: style === "pills" ? width + Design.spacing.tight : 24
  readonly property color ink: urgent ? controller.workspaceUrgent : selected ? controller.controlActiveIcon : foreground
  readonly property color accent: selected ? controller.controlActiveIcon : urgent ? controller.workspaceUrgent
    : occupied ? foreground : controller.controlSecondaryText
  sourceComponent: {
    switch (style) {
    case "numbers": return digits
    case "arcade": return arcade
    case "applications": return application
    case "rings": return ring
    case "dashes":
    case "bars": return stroke
    default: return shape
    }
  }

  Component {
    id: stroke
    Rectangle {
      readonly property bool vertical: indicator.style === "bars"
      width: vertical ? 6 : indicator.selected ? 24 : indicator.occupied ? 14 : 8
      height: vertical ? (indicator.selected ? 18 : indicator.occupied ? 11 : 5) : 4
      // Keep the bars on a common baseline while their heights animate.
      transform: Translate { y: indicator.style === "bars" ? (18 - indicator.height) / 2 : 0 }
      radius: Math.min(width, height) / 2
      color: indicator.accent
      opacity: indicator.selected || indicator.occupied || indicator.urgent ? 1 : 0.4
      Behavior on width { NumberAnimation { duration: Design.motion.enter; easing.type: Easing.OutQuad } }
      Behavior on height { NumberAnimation { duration: Design.motion.enter; easing.type: Easing.OutQuad } }
    }
  }

  Component {
    id: ring
    Rectangle {
      width: indicator.selected ? 18 : 14
      height: width
      radius: width / 2
      color: "transparent"
      border.color: indicator.accent
      border.width: indicator.selected ? 3 : 2
      opacity: indicator.selected || indicator.occupied || indicator.urgent ? 1 : 0.45
      Rectangle {
        anchors.centerIn: parent
        visible: indicator.occupied
        width: 6
        height: 6
        radius: 3
        color: indicator.accent
      }
    }
  }

  Component {
    id: application
    Item {
      width: 24
      height: 24
      Image {
        id: icon
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -1
        width: 16
        height: 16
        sourceSize: Qt.size(width, height)
        fillMode: Image.PreserveAspectFit
        source: indicator.appIcon
      }
      Text {
        anchors.centerIn: parent
        visible: icon.status !== Image.Ready
        text: indicator.occupied ? String(indicator.number) : "·"
        font.family: indicator.controller.fontFamily
        font.pixelSize: indicator.fontSize
        color: indicator.accent
      }
      Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: indicator.urgent ? 2 : 0
        visible: indicator.selected
        width: 18
        height: 3
        radius: 1.5
        color: indicator.accent
      }
    }
  }

  Component {
    id: arcade
    ArcadeIndicator {
      active: indicator.selected
      full: indicator.occupied
      foreground: indicator.foreground
      outline: indicator.urgent ? indicator.controller.workspaceUrgent : foreground
      transitionTick: indicator.transitionTick
      onActivated: indicator.activated()
    }
  }

  Component {
    id: shape
    Rectangle {
      readonly property bool pill: indicator.style === "pills"
      readonly property bool emptyPill: pill && !indicator.selected && !indicator.occupied && !indicator.urgent
      property real hoverAmount: pill && indicator.hovered ? 1 : 0
      Behavior on hoverAmount {
        NumberAnimation {
          duration: indicator.hovered ? 120 : Design.motion.press
          easing.type: Easing.OutQuad
        }
      }
      width: pill ? Design.workspacePillSize * (indicator.selected ? 2 : 1) : (indicator.selected ? 12 : 8)
      height: pill ? Design.workspacePillSize : width
      scale: emptyPill ? 0.75 : 1
      Behavior on scale { NumberAnimation { duration: Design.motion.enter; easing.type: Easing.OutQuad } }
      radius: height / 2
      color: !pill ? (indicator.selected || indicator.occupied ? indicator.ink : "transparent")
        : emptyPill ? "transparent"
        : indicator.selected || indicator.urgent ? indicator.accent
        : Qt.tint(indicator.controller.controlSecondaryText, Qt.alpha(indicator.foreground, 0.35 + 0.65 * hoverAmount))
      border.color: !pill ? indicator.ink : emptyPill ? indicator.controller.controlSecondaryText : indicator.controller.workspaceEdge
      border.width: emptyPill ? 2 : 1
      opacity: indicator.selected || indicator.occupied || indicator.urgent ? 1
        : pill ? Math.min(1, indicator.controller.workspaceEmptyOpacity + 0.2 * hoverAmount) : 0.55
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
    color: indicator.controller.workspaceUrgent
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

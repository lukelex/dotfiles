pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Item {
  id: action
  property bool checkableAction: true
  property bool warning: false
  property bool showState: false
  property bool busy: false
  enabled: !busy
  readonly property bool stacked: !showState && height >= 48
  opacity: enabled ? 1 : Design.settings.disabled
  Accessible.role: checkableAction ? Accessible.CheckBox : Accessible.Button
  Accessible.name: title
  Accessible.description: busy ? "Applying…" : ""
  Accessible.checkable: checkableAction
  Accessible.checked: active
  Accessible.onPressAction: { if (enabled) activated() }
  activeFocusOnTab: true
  Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activated() }
  Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activated() }
  Keys.onEnterPressed: event => { if (!event.isAutoRepeat) activated() }
  SettingsHint {
    controller: action.controller
    requested: (actionLabel.truncated || (action.checkableAction && !action.showState)) && (actionArea.containsMouse || action.activeFocus)
    text: action.title + (action.checkableAction ? (action.active ? ": on" : ": off") : "")
  }

  required property bool active
  required property var controller
  required property string iconName
  required property string title
  signal activated()

  Rectangle {
    anchors.fill: parent
    border.color: action.activeFocus ? action.controller.controlActiveIcon : action.controller.controlSurfaceBorder
    border.width: action.activeFocus ? Design.stroke.focus : Design.stroke.outline
    color: Design.actionFill(action.controller, action.active, actionArea.containsMouse, actionArea.pressed)
    Behavior on color {
      enabled: action.visible && !(action.controller.notificationService?.reduceMotion ?? true)
      ColorAnimation { duration: actionArea.pressed ? Design.motion.press : Design.motion.hover }
    }
    radius: 14
  }

  Grid {
    id: content
    anchors.centerIn: parent
    readonly property real available: action.width - (action.showState ? 24 : 8)
    columns: action.stacked ? 1 : 2
    horizontalItemAlignment: Grid.AlignHCenter
    verticalItemAlignment: Grid.AlignVCenter
    spacing: action.showState ? Design.spacing.related : Design.spacing.tight

    LucideIcon {
      color: action.warning ? action.controller.controlWarningText
        : action.active ? action.controller.controlActiveIcon : action.controller.controlSecondaryText
      height: action.showState ? Design.icon.section : Design.icon.header
      source: action.controller.icon(action.iconName)
      width: height
    }

    Column {
      width: action.showState ? Math.max(0, content.available - Design.icon.section - content.spacing)
        : Math.min(actionLabel.implicitWidth, Math.max(0, content.available - (action.stacked ? 0 : Design.icon.header + content.spacing)))
      spacing: Design.spacing.tight
      Text {
        id: actionLabel
        width: parent.width
        color: action.warning ? action.controller.controlWarningText : action.controller.controlPrimaryText
        font.family: action.controller.fontFamily
        font.pixelSize: Design.typography.body
        font.bold: action.showState
        textFormat: Text.PlainText
        text: action.title
        elide: Text.ElideRight
      }
      Text {
        visible: action.showState
        color: action.controller.controlSecondaryText
        font.family: action.controller.fontFamily
        font.pixelSize: Design.typography.caption
        text: action.busy ? "Applying…" : action.active ? "On" : "Off"
      }
    }
  }

  MouseArea {
    id: actionArea
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    property bool activeAtPress: false
    onPressed: activeAtPress = action.active
    onClicked: {
      if (!action.checkableAction || activeAtPress === action.active)
        action.activated()
    }
  }
}

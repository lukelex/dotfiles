pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Item {
  id: action
  property bool checkableAction: true
  Accessible.role: checkableAction ? Accessible.CheckBox : Accessible.Button
  Accessible.name: title
  Accessible.checkable: checkableAction
  Accessible.checked: active
  Accessible.onPressAction: activated()
  activeFocusOnTab: true
  Keys.onSpacePressed: event => { if (!event.isAutoRepeat) activated() }
  Keys.onReturnPressed: event => { if (!event.isAutoRepeat) activated() }
  Keys.onEnterPressed: event => { if (!event.isAutoRepeat) activated() }
  SettingsHint {
    controller: action.controller
    requested: (action.checkableAction || actionLabel.truncated) && (actionArea.containsMouse || action.activeFocus)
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
    color: action.active ? action.controller.controlActive : actionArea.containsMouse ? action.controller.controlHover : action.controller.controlSurface
    Behavior on color {
      enabled: action.visible && !(action.controller.notificationService?.reduceMotion ?? true)
      ColorAnimation { duration: Design.motion.exit }
    }
    radius: 14
  }

  Grid {
    anchors.centerIn: parent
    width: parent.width - 8
    columns: action.height < 48 ? 2 : 1
    horizontalItemAlignment: Grid.AlignHCenter
    verticalItemAlignment: Grid.AlignVCenter
    spacing: Design.spacing.tight

    LucideIcon {
      color: action.active ? action.controller.controlPrimaryText : action.controller.controlSecondaryText
      height: Design.icon.header
      source: action.controller.icon(action.iconName)
      width: height
    }

    Text {
      id: actionLabel
      horizontalAlignment: Text.AlignHCenter
      color: action.controller.controlPrimaryText
      font.family: action.controller.fontFamily
      font.pixelSize: Design.typography.body
      textFormat: Text.PlainText
      text: action.title
      width: Math.max(0, parent.width - (parent.columns === 2 ? Design.icon.header + parent.spacing : 0))
      elide: Text.ElideRight
    }
  }

  MouseArea {
    id: actionArea
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: action.activated()
  }
}

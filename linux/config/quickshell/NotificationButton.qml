import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Controls.AbstractButton {
  id: button

  required property var controller
  property string iconName: ""
  property int iconSize: 14
  property string description: text
  property bool keyboardEnabled: true
  property bool quiet: false
  property real maximumWidth: implicitWidth
  property color foregroundColor: controller.controlPrimaryText

  implicitWidth: text ? label.implicitWidth + 20 : Design.panel.headerHeight
  implicitHeight: Math.max(Design.panel.headerHeight, text ? label.implicitHeight + 12 : iconSize + 12)
  width: Math.min(implicitWidth, maximumWidth)
  height: implicitHeight
  hoverEnabled: true
  focusPolicy: keyboardEnabled ? Qt.StrongFocus : Qt.NoFocus
  onKeyboardEnabledChanged: { if (!keyboardEnabled) focus = false }
  opacity: enabled ? 1 : 0.45
  Accessible.name: description
  Accessible.onPressAction: { if (enabled) clicked() }
  Keys.onReturnPressed: event => { if (!event.isAutoRepeat && enabled) clicked() }
  Keys.onEnterPressed: event => { if (!event.isAutoRepeat && enabled) clicked() }

  background: Rectangle {
    radius: Design.radius.control
    color: Design.actionFill(button.controller, false, button.hovered, button.down,
      button.quiet ? "transparent" : button.controller.controlBackground)
    border.width: button.visualFocus ? Design.stroke.focus : button.quiet ? 0 : Design.stroke.outline
    border.color: button.activeFocus ? button.controller.controlActiveIcon : button.controller.controlSurfaceBorder
  }

  contentItem: Item {
    Text {
      id: label
      anchors.centerIn: parent
      width: Math.max(1, button.width - 20)
      text: button.text
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      horizontalAlignment: Text.AlignHCenter
      visible: text.length > 0
      color: button.foregroundColor
      font.family: button.controller.fontFamily
      font.pixelSize: Design.typography.caption
    }
    LucideIcon {
      anchors.centerIn: parent
      width: button.iconSize
      height: width
      visible: !button.text && button.iconName !== ""
      source: visible ? button.controller.icon(button.iconName) : ""
      color: button.foregroundColor
    }
  }

  NotificationHint {
    controller: button.controller
    visible: button.enabled && button.description !== "" && button.description !== button.text
      && (button.hovered || button.activeFocus)
    text: button.description
  }
  HoverHandler { cursorShape: button.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor }
}

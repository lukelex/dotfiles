pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Controls.TextField {
  id: input
  required property var controller
  property string unit: ""
  property bool invalid: false
  implicitHeight: Design.settings.control
  padding: 8
  rightPadding: unit ? suffix.implicitWidth + 16 : 8
  Text {
    id: suffix
    anchors.right: parent.right
    anchors.rightMargin: 8
    anchors.verticalCenter: parent.verticalCenter
    font: input.font
    text: input.unit
    color: input.controller.controlSecondaryText
  }
  font.family: controller.fontFamily
  font.pixelSize: Design.typography.body
  color: controller.controlPrimaryText
  placeholderTextColor: controller.controlSecondaryText
  selectionColor: controller.controlActive
  selectedTextColor: controller.controlPrimaryText
  selectByMouse: true
  opacity: enabled ? 1 : Design.settings.disabled
  background: Rectangle {
    radius: Design.radius.control
    color: input.controller.controlSurface
    border.width: input.activeFocus || input.invalid ? Design.stroke.focus : Design.stroke.outline
    border.color: input.invalid ? input.controller.controlWarningText
      : input.activeFocus ? input.controller.controlActiveIcon : input.controller.controlSurfaceBorder
  }
  SettingsHint {
    controller: input.controller
    text: input.text
    requested: input.echoMode === TextInput.Normal && input.contentWidth > input.width - input.leftPadding - input.rightPadding
      && (input.hovered || input.activeFocus)
  }
}

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

Text {
  required property var controller
  Layout.fillWidth: true
  textFormat: Text.PlainText
  wrapMode: Text.Wrap
  font.family: controller.fontFamily
  font.pixelSize: Design.settings.label
  color: controller.controlPrimaryText
}

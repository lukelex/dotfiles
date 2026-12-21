pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: controls
  required property var controller
  readonly property var choices: controller.powerProfileChoices ?? []
  readonly property var service: controller.powerService
  spacing: 10

  Column {
    width: parent.width
    visible: controls.controller.powerProfileAvailable && controls.choices.length > 0
    spacing: Design.spacing.small
    Grid {
      id: profileGrid
      width: parent.width
      spacing: Design.spacing.small
      columns: Math.max(1, Math.min(Math.floor(width / 106), controls.choices.length))
      Repeater {
        model: controls.choices
        delegate: QuickAction {
          required property string modelData
          controller: controls.controller
          width: (profileGrid.width + profileGrid.spacing) / profileGrid.columns - profileGrid.spacing
          height: 56
          active: modelData === controls.controller.powerProfile
          Accessible.role: Accessible.RadioButton
          iconName: active ? "circle-check" : "gauge"
          enabled: !controls.service?.requestedProfile
          title: ["power-saver", "low-power"].includes(modelData) ? "Power saver"
            : modelData.charAt(0).toUpperCase() + modelData.slice(1).replace(/-/g, " ")
          onActivated: controls.controller.selectPowerProfile(modelData)
        }
      }
    }
    Text {
      width: parent.width
      text: controls.controller.powerProfileDegradation
      visible: text !== ""
      wrapMode: Text.Wrap
      font.family: controls.controller.fontFamily
      font.pixelSize: Design.typography.caption
      color: controls.controller.controlSecondaryText
    }
  }
  Text {
    width: parent.width
    text: controls.service?.requestedProfile ? "Switching profile…" : controls.service?.profileError
      || (controls.choices.length ? "" : "Power profile choices unavailable.")
    visible: text !== ""
    wrapMode: Text.Wrap
    font.family: controls.controller.fontFamily
    font.pixelSize: Design.typography.caption
    color: controls.controller.controlSecondaryText
  }
}

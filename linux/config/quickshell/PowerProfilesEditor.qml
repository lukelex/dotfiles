pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: controls
  required property var controller
  readonly property var choices: controller.powerProfileChoices ?? []
  readonly property var service: controller.powerService
  spacing: 10

  function profileLabel(value) {
    return ["power-saver", "low-power"].includes(value) ? "Power saver"
      : value.charAt(0).toUpperCase() + value.slice(1).replace(/-/g, " ")
  }

  Column {
    width: parent.width
    visible: controls.controller.powerProfileAvailable && controls.choices.length > 0
    spacing: Design.spacing.small
    SegmentedChoice {
      width: parent.width
      controller: controls.controller
      enabled: !controls.service?.requestedProfile
      choices: controls.choices.map(value => ({ value, label: controls.profileLabel(value) }))
      selected: controls.controller.powerProfile
      onChosen: value => controls.controller.selectPowerProfile(value)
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
    text: controls.service?.requestedProfile ? "Switching to " + controls.profileLabel(controls.service.requestedProfile) + "…" : controls.service?.profileError
      || (controls.choices.length ? "" : "Power profile choices unavailable.")
    visible: text !== ""
    wrapMode: Text.Wrap
    font.family: controls.controller.fontFamily
    font.pixelSize: Design.typography.caption
    color: controls.service?.profileError ? controls.controller.controlWarningText : controls.controller.controlSecondaryText
  }
}

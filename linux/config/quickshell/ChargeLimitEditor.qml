pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: editor
  required property var controller
  readonly property var service: controller.powerService
  readonly property var snapshot: service?.panelData ?? ({})
  visible: controller.batteryAvailable && (!!snapshot.device || !!service?.limitError)
  spacing: Design.spacing.small

  Grid {
    width: parent.width
    columns: width >= 360 && limits.visible ? 2 : 1
    spacing: Design.spacing.small
    verticalItemAlignment: Grid.AlignVCenter
    SectionHeading {
      width: parent.columns === 2 ? parent.width - limits.width - parent.spacing : parent.width
      controller: editor.controller
      title: "Charging limit"
      iconName: "battery-charging"
    }
    SegmentedChoice {
      id: limits
      width: parent.columns === 2 ? 192 : parent.width
      visible: !!editor.snapshot.device
      controller: editor.controller
      enabled: !editor.service?.panelBusy
      choices: [{ value: true, label: editor.snapshot.limit ? editor.snapshot.limit + "%" : "Limited" },
        { value: false, label: "100%" }]
      selected: editor.snapshot.limited
      onChosen: value => editor.service.setChargeLimit(value)
    }
  }
  Text {
    width: parent.width
    visible: text !== ""
    text: editor.service?.limitRequest ? "Applying charging limit…" : editor.service?.limitError ?? ""
    wrapMode: Text.Wrap
    font.family: editor.controller.fontFamily
    font.pixelSize: Design.typography.caption
    color: editor.controller.controlSecondaryText
  }
}

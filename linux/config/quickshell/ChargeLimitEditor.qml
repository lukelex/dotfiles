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

  Text {
    text: "Charging limit"
    font.family: editor.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: editor.controller.controlPrimaryText
  }
  Row {
    width: parent.width
    spacing: Design.spacing.small
    visible: !!editor.snapshot.device
    Repeater {
      model: [true, false]
      delegate: QuickAction {
        required property bool modelData
        controller: editor.controller
        width: (editor.width - Design.spacing.small) / 2
        height: 44
        enabled: !editor.service?.panelBusy
        active: modelData === editor.snapshot.limited
        Accessible.role: Accessible.RadioButton
        iconName: active ? "circle-check" : "battery"
        title: modelData ? (editor.snapshot.limit ? editor.snapshot.limit + "%" : "Limited") : "100%"
        onActivated: editor.service.setChargeLimit(modelData)
      }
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

pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: controls
  required property var popup
  required property var closeButtonItem
  readonly property var battery: popup.controller
  readonly property var snapshot: battery.powerService?.panelData ?? ({})
  spacing: Design.spacing.row

  PanelSection {
    width: parent.width
    visible: controls.popup.controller.batteryAvailable
    controller: controls.battery

    Column {
      width: parent.width
      spacing: Design.spacing.related

      Row {
        width: parent.width
        spacing: 8

        BatteryIcon {
          id: chargeIcon
          anchors.verticalCenter: parent.verticalCenter
          height: Design.icon.section
          controller: controls.battery
          percentage: controller.batteryPercentage
          charging: controller.batteryState === "charging" || controller.batteryState === "pending-charge"
          color: low ? controller.controlWarningText : controller.controlActiveIcon
        }

        Text {
          id: batterySummary
          anchors.verticalCenter: parent.verticalCenter
          color: chargeIcon.low ? chargeIcon.color : controls.battery.controlPrimaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: Design.typography.heading
          font.bold: true
          text: controls.battery.batteryPercentage + "%"
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(1, parent.width - chargeIcon.width - batterySummary.width - parent.spacing * 2)
          horizontalAlignment: Text.AlignRight
          color: controls.battery.controlPrimaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: Design.typography.body
          wrapMode: Text.Wrap
          readonly property string stateLabel: ({
            charging: "Charging", discharging: "Discharging", "pending-charge": "Charging paused",
            "pending-discharge": "Power connected", "fully-charged": "Fully charged"
          })[controls.battery.batteryState] || "Status unavailable"
          text: controls.battery.batteryTime && ["charging", "discharging"].includes(controls.battery.batteryState)
            ? controls.battery.batteryTime + (controls.battery.batteryState === "charging" ? " until full" : " remaining")
            : stateLabel + (controls.battery.batteryState === "pending-charge" && controls.snapshot.limited && controls.snapshot.limit
              ? " · " + controls.snapshot.limit + "% limit" : "")
          Accessible.name: text.startsWith(stateLabel) ? text : stateLabel + " · " + text
        }
      }

      UsageMeter {
        width: parent.width
        controller: controls.battery
        fraction: controls.battery.batteryPercentage / 100
        limit: controls.snapshot.device && controls.snapshot.limited ? controls.snapshot.limit / 100 : NaN
        fill: chargeIcon.low ? chargeIcon.color : controller.controlSliderFill
      }

      BatteryFlow {
        id: flow
        width: parent.width
        controller: controls.battery
        visible: !history.visible || !unplugged
      }

      BatteryHistory {
        id: history
        width: parent.width
        controller: controls.battery
        currentReading: flow.unplugged ? "Now " + flow.watts(flow.rate) : ""
      }

      Text {
        width: parent.width
        visible: text.length > 0
        color: controls.popup.controller.controlSecondaryText
        font.family: controls.popup.controller.fontFamily
        font.pixelSize: 11
        wrapMode: Text.WordWrap
        readonly property var bar: controls.popup.controller
        text: [bar.batteryCapacity > 0 && bar.batteryEnergy >= 0
          ? bar.batteryEnergy.toFixed(1) + " / " + bar.batteryCapacity.toFixed(1) + " Wh" : "",
          bar.batteryHealthAvailable ? "Health " + Math.round(bar.batteryHealth) + "%" : ""].filter(Boolean).join(" · ")
      }
    }
  }

  SectionHeading {
    width: parent.width
    visible: controls.popup.controller.powerProfileAvailable
    controller: controls.battery
    iconName: "gauge"
    title: "Power profile"
  }
  PowerProfilesEditor {
    width: parent.width
    visible: controller.powerProfileAvailable
    controller: controls.popup.controller
  }
  ChargeLimitEditor {
    width: parent.width
    controller: controls.popup.controller
  }
}

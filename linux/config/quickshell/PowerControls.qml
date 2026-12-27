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

        LucideIcon {
          anchors.verticalCenter: parent.verticalCenter
          height: Design.icon.section
          width: height
          source: controls.popup.controller.icon(controls.popup.controller.batteryIcon())
          color: controls.popup.controller.batteryAvailable && controls.popup.controller.batteryPercentage < 15
            ? controls.battery.controlWarningText : controls.battery.controlActiveIcon
        }

        Text {
          id: batterySummary
          anchors.verticalCenter: parent.verticalCenter
          color: controls.popup.controller.controlPrimaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: Design.typography.heading
          font.bold: true
          text: controls.battery.batteryPercentage + "%"
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(1, parent.width - Design.icon.section - batterySummary.width - parent.spacing * 2)
          horizontalAlignment: Text.AlignRight
          color: controls.battery.controlPrimaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: Design.typography.body
          wrapMode: Text.Wrap
          text: controls.battery.batteryTime && ["charging", "discharging"].includes(controls.battery.batteryState)
            ? controls.battery.batteryTime + (controls.battery.batteryState === "charging" ? " until full" : " remaining") : ""
        }
      }

      UsageMeter {
        width: parent.width
        controller: controls.battery
        fraction: controls.battery.batteryPercentage / 100
        limit: controls.snapshot.device && controls.snapshot.limited ? controls.snapshot.limit / 100 : NaN
        fill: fraction < 0.15 ? controller.urgent : controller.controlSliderFill
      }

      Row {
        width: parent.width
        spacing: Design.spacing.small
        Text {
          width: Math.max(1, parent.width - rate.width - parent.spacing)
          color: controls.battery.controlSecondaryText
          font.family: controls.battery.fontFamily
          font.pixelSize: Design.typography.body
          wrapMode: Text.Wrap
          text: controls.battery.batteryState === "charging" ? "Charging"
            : controls.battery.batteryState === "discharging" ? "Discharging"
            : controls.battery.batteryState === "pending-charge" ? "Charging paused"
            : controls.battery.batteryState === "pending-discharge" ? "Power connected"
            : controls.battery.batteryState === "fully-charged" ? "Fully charged" : "Status unavailable"
        }
        Text {
          id: rate
          color: controls.battery.controlPrimaryText
          font.family: controls.battery.fontFamily
          font.pixelSize: Design.typography.body
          text: ["charging", "discharging"].includes(controls.battery.batteryState)
            ? (controls.battery.batteryRateAvailable ? controls.battery.batteryWatts.toFixed(1) + " W" : "Rate unavailable")
            : controls.battery.batteryState === "pending-charge" && controls.snapshot.limited && controls.snapshot.limit
              ? controls.snapshot.limit + "% limit" : ""
        }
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
  BatteryHistory {
    width: parent.width
    controller: controls.battery
  }
}

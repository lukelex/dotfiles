pragma ComponentBehavior: Bound

import QtQuick
import "DesignTokens.js" as Design

Column {
  id: controls
  required property var popup
  required property var closeButtonItem
  spacing: 10

  Rectangle {
    width: parent.width
    height: batteryDetails.implicitHeight + Design.spacing.card * 2
    visible: controls.popup.controller.batteryAvailable
    color: controls.popup.controller.controlSurface
    radius: Design.radius.card

    Column {
      id: batteryDetails
      x: Design.spacing.card
      y: Design.spacing.card
      width: parent.width - Design.spacing.card * 2
      spacing: Design.spacing.related

      Row {
        width: parent.width
        spacing: 8

        LucideIcon {
          anchors.verticalCenter: parent.verticalCenter
          height: 16
          width: 16
          source: controls.popup.controller.icon(controls.popup.controller.batteryIcon())
          color: controls.popup.controller.batteryAvailable && controls.popup.controller.batteryPercentage < 15
            ? controls.popup.controller.urgent : controls.popup.controller.controlSecondaryText
        }

        Text {
          id: batterySummary
          anchors.verticalCenter: parent.verticalCenter
          color: controls.popup.controller.controlPrimaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: 12
          text: "Battery"
        }

        Text {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - 16 - batterySummary.width - parent.spacing * 2
          horizontalAlignment: Text.AlignRight
          color: controls.popup.controller.batteryAvailable && controls.popup.controller.batteryPercentage < 15
            ? controls.popup.controller.urgent : controls.popup.controller.controlSecondaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: 11
          text: controls.popup.controller.batteryPercentage + "%"
        }
      }

      Rectangle {
        width: parent.width
        height: 6
        radius: 3
        color: controls.popup.controller.controlSliderTrack

        Rectangle {
          width: parent.width * Math.max(0, Math.min(100, controls.popup.controller.batteryPercentage)) / 100
          height: parent.height
          radius: parent.radius
          color: controls.popup.controller.batteryPercentage < 15
            ? controls.popup.controller.urgent : controls.popup.controller.controlSliderFill
        }
      }

      Item {
        width: parent.width
        height: Math.max(batteryRate.implicitHeight, batteryTime.implicitHeight)

        Text {
          id: batteryRate
          anchors.left: parent.left
          anchors.right: batteryTime.left
          anchors.rightMargin: batteryTime.visible ? 12 : 0
          color: controls.popup.controller.controlSecondaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: 11
          elide: Text.ElideRight
          text: controls.popup.controller.batteryState === "charging" || controls.popup.controller.batteryState === "discharging"
            ? (controls.popup.controller.batteryState === "charging" ? "Charging" : "Discharging")
              + (controls.popup.controller.batteryRateAvailable
                ? " at " + controls.popup.controller.batteryWatts.toFixed(1) + " W" : " · Rate unavailable")
            : controls.popup.controller.batteryState === "pending-charge" ? "Charging paused"
            : controls.popup.controller.batteryState === "pending-discharge" ? "Power connected"
            : controls.popup.controller.batteryState === "fully-charged" ? "Fully charged" : "Status unavailable"
        }

        Text {
          id: batteryTime
          anchors.right: parent.right
          width: Math.min(implicitWidth, parent.width / 2)
          visible: text.length > 0
          horizontalAlignment: Text.AlignRight
          color: controls.popup.controller.controlSecondaryText
          font.family: controls.popup.controller.fontFamily
          font.pixelSize: 11
          elide: Text.ElideRight
          text: controls.popup.controller.batteryTime
            && (controls.popup.controller.batteryState === "charging" || controls.popup.controller.batteryState === "discharging")
            ? controls.popup.controller.batteryTime + (controls.popup.controller.batteryState === "charging" ? " until full" : " remaining") : ""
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

  BatteryHistory {
    width: parent.width
    controller: controls.popup.controller
  }

  Text {
    visible: controls.popup.controller.powerProfileAvailable
    text: "Power profile"
    font.family: controls.popup.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: controls.popup.controller.controlPrimaryText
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

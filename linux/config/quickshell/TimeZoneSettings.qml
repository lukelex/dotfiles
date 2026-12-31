pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design
import "ZoneDisplay.js" as Zones

SettingsSection {
  id: card
  required property var hostPage
  readonly property var prefs: controller.preferences
  readonly property var service: controller.timezoneService ?? null
  readonly property string current: hostPage.snapshot?.zone ?? ""
  readonly property var zones: hostPage.snapshot?.zones ?? []
  readonly property var details: hostPage.snapshot?.zoneDetails ?? ({})
  readonly property string home: prefs.value("dateTime.homeZone", "")
  readonly property string away: prefs.value("dateTime.awayZone", "")
  readonly property bool showSystem: !current || (current !== home && current !== away)
  readonly property bool canEdit: prefs.ready && !prefs.busy
  readonly property bool canSwitch: !hostPage.busy && !service?.applying
  readonly property string observed: service?.currentZone ?? ""
  onObservedChanged: {
    if (observed && current && observed !== current && !hostPage.busy && hostPage.visible)
      hostPage.run()
  }
  title: "Time zone"
  iconName: "globe"

  function clock(zone: string): var {
    return Zones.clock(details[zone], details[current], controller.currentDate,
      prefs.value("clock.hourFormat", "24") === "12")
  }
  function change(zone: string): void {
    if (canSwitch && zone !== current && zones.includes(zone)) {
      hostPage.failedZone = ""
      hostPage.requestedZone = zone
      hostPage.run("zone", { value: zone })
    }
  }
  component Divider: Rectangle {
    Layout.fillWidth: true
    implicitHeight: 1
    color: card.controller.controlSurfaceBorder
  }
  Repeater {
    model: ["System", "Home", "Away"]
    delegate: ColumnLayout {
      id: row
      required property string modelData
      required property int index
      readonly property string key: index === 1 ? "dateTime.homeZone" : index === 2 ? "dateTime.awayZone" : ""
      readonly property string zone: index === 0 ? card.current : index === 1 ? card.home : card.away
      readonly property bool current: !!zone && zone === card.current
      readonly property bool available: card.zones.includes(zone)
      readonly property var clock: card.clock(zone)
      readonly property bool requested: !!key && card.hostPage.revealKey === key && card.visible
      onRequestedChanged: if (requested) Qt.callLater(reveal)
      function reveal() {
        if (!requested) return
        card.hostPage.settingsWindow.revealRow(row)
        card.hostPage.revealKey = ""
      }
      Layout.fillWidth: true
      visible: index !== 0 || card.showSystem
      spacing: Design.spacing.related
      Divider { visible: row.index === 2 || (row.index === 1 && card.showSystem) }
      GridLayout {
        Layout.fillWidth: true
        columns: !row.zone || width >= 490 ? 2 : 1
        columnSpacing: Design.spacing.related
        rowSpacing: Design.spacing.small
        RowLayout {
          Layout.fillWidth: true
          spacing: Design.spacing.related
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Design.spacing.tight
            PageText {
              controller: card.controller
              font.bold: true
              text: row.modelData + (row.zone ? " · " + Zones.place(row.zone, card.details[row.zone]) : "")
            }
            PageText {
              controller: card.controller
              color: card.controller.controlSecondaryText
              text: !row.zone ? (row.index ? "Not set" : "Unavailable")
                : row.zone + (!row.available && !row.current ? " · Unavailable" : "")
              visible: text !== row.zone || row.zone.includes("/")
            }
          }
          ColumnLayout {
            visible: !!row.clock
            Layout.minimumWidth: implicitWidth
            spacing: Design.spacing.tight
            PageText {
              controller: card.controller
              horizontalAlignment: Text.AlignRight
              font.bold: true
              text: row.clock?.time ?? ""
            }
            PageText {
              controller: card.controller
              horizontalAlignment: Text.AlignRight
              color: card.controller.controlSecondaryText
              text: [row.clock?.day, row.clock?.offset].filter(Boolean).join("\n")
            }
          }
        }
        RowLayout {
          spacing: Design.spacing.small
          Layout.alignment: Qt.AlignRight
          Layout.minimumWidth: row.zone && !!row.key ? 124 : 0
          RowLayout {
            visible: row.current
            LucideIcon {
              Layout.preferredWidth: Design.icon.header
              Layout.preferredHeight: Design.icon.header
              source: card.controller.icon("circle-check")
              color: card.controller.controlActiveIcon
            }
            PageText {
              controller: card.controller
              text: "Current"
            }
          }
          SettingsButton {
            controller: card.controller
            visible: !!row.key && !row.zone
            text: "Set " + row.modelData
            enabled: card.canEdit && card.zones.length > 0
            onClicked: picker.edit(row.key, row.modelData)
          }
          SettingsButton {
            objectName: "switch" + row.modelData
            controller: card.controller
            visible: !!row.key && !!row.zone && !row.current && row.available
            text: card.hostPage.requestedZone === row.zone ? "Switching…" : "Switch"
            description: "Switch to " + row.modelData + ": " + row.zone
            enabled: card.canSwitch && card.canEdit
            onClicked: card.change(row.zone)
          }
          SettingsButton {
            id: manage
            objectName: "manage" + row.modelData
            controller: card.controller
            visible: !!row.key && !!row.zone
            enabled: card.canEdit
            iconName: "ellipsis"
            description: "Manage " + row.modelData + " time zone"
            onClicked: menu.popup(manage, width - menu.width, height + Design.spacing.tight)
            Controls.Menu {
              id: menu
              width: 154
              padding: Design.spacing.tight
              background: Rectangle {
                radius: Design.radius.control
                color: card.controller.controlSurface
                border.color: card.controller.controlBorder
              }
              delegate: Controls.MenuItem {
                id: action
                implicitHeight: Design.settings.control
                contentItem: PageText {
                  controller: card.controller
                  text: action.text
                  verticalAlignment: Text.AlignVCenter
                }
                background: Rectangle {
                  radius: Design.radius.control
                  color: Design.actionFill(card.controller, false, action.highlighted, action.down, "transparent")
                  border.width: action.visualFocus ? Design.stroke.focus : 0
                  border.color: card.controller.controlActiveIcon
                }
              }
              Controls.Action {
                text: "Edit " + row.modelData
                onTriggered: picker.edit(row.key, row.modelData)
              }
              Controls.Action {
                text: "Clear " + row.modelData
                onTriggered: card.prefs.setValue(row.key, "")
              }
            }
          }
        }
      }
      PageText {
        controller: card.controller
        visible: !!text
        text: card.prefs.busy && card.prefs.activeKeys.includes(row.key) ? "Saving…"
          : card.prefs.errorKeys.includes(row.key) ? card.prefs.error : ""
      }
    }
  }
  Divider {}
  Flow {
    Layout.fillWidth: true
    spacing: Design.spacing.small
    SettingsButton {
      controller: card.controller
      text: "Change system time zone…"
      enabled: card.canSwitch && card.zones.length > 0
      onClicked: picker.edit("", "System")
    }
    SettingsButton {
      controller: card.controller
      text: "Retry"
      visible: !!card.hostPage.failedZone && card.zones.includes(card.hostPage.failedZone)
      enabled: card.canSwitch
      onClicked: card.change(card.hostPage.failedZone)
    }
  }
  PageText {
    controller: card.controller
    visible: !!card.hostPage.failedZone
    color: card.controller.controlWarningText
    text: "Could not confirm the switch to " + card.hostPage.failedZone + ". " + card.hostPage.error
  }
  PageText {
    controller: card.controller
    color: card.controller.controlSecondaryText
    text: "Changes to system time and locale affect all users and may require authentication."
  }
  Divider {}
  ColumnLayout {
    Layout.fillWidth: true
    spacing: Design.spacing.tight
    PageText { controller: card.controller; font.bold: true; text: "Automatic suggestions" }
    PageText {
      controller: card.controller
      color: card.controller.controlSecondaryText
      text: {
        const service = card.service
        if (!service) return "Unavailable"
        if (service.applying) return "Changing the system time zone…"
        if (card.controller.vpnService?.connected) return "Paused while connected to a VPN."
        if (service.checking) return "Checking location…"
        if (!service.checked) return "Waiting for the first location check."
        if (!service.detectedZone) return "Last check unavailable. VPNs and tunnels can prevent detection."
        if (service.detectedZone === card.current) return "Last detected location matches the system time zone."
        if (service.suppressed(service.detectedZone)) return service.detectedZone + " dismissed until Monday."
        return "Last detected: " + service.detectedZone + ". Switching requires confirmation."
      }
    }
  }
  ZonePicker {
    id: picker
    section: card
  }
}

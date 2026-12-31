pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "DesignTokens.js" as Design

DesktopPage {
  id: page
  readonly property var mic: controller.audioService
  readonly property var camera: controller.webcamService
  readonly property var capture: controller.captureService
  readonly property var activity: [
    { label: "Microphone", icon: "mic", available: mic?.monitoringAvailable,
      apps: (mic?.recordingApplications ?? []).map(app => app.name + (app.muted ? " · muted" : "")) },
    { label: "Camera", icon: "webcam", available: camera?.monitoringAvailable,
      apps: camera?.recordingApplications ?? [] },
    { label: "Screen sharing", icon: "monitor", available: !!capture && Pipewire.ready,
      apps: capture?.sharing ?? [] }
  ]
  property var events: []
  readonly property string summary: activity.map(item => item.label + ": "
    + (item.apps.join(", ") || (item.available ? "No activity detected" : "Monitoring unavailable"))).join("\n")
  onSummaryChanged: {
    if (visible && events) events = [Qt.formatTime(new Date(), "HH:mm:ss") + "\n" + summary].concat(events).slice(0, 12)
  }
  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "Capture activity"
    searchKey: "capture"
    iconName: "shield"
    Repeater {
      model: page.activity.length
      delegate: RowLayout {
        id: resource
        required property int index
        readonly property var dataRow: page.activity[index]
        Layout.fillWidth: true
        spacing: Design.spacing.related
        LucideIcon {
          Layout.preferredWidth: Design.icon.header
          Layout.preferredHeight: Design.icon.header
          source: page.controller.icon(resource.dataRow.icon)
          color: page.controller.controlSecondaryText
        }
        GridLayout {
          Layout.fillWidth: true
          columns: width >= 340 ? 2 : 1
          rowSpacing: Design.spacing.tight
          PageText {
            controller: page.controller
            text: resource.dataRow.label
            font.bold: true
            Layout.preferredWidth: 130
            Layout.fillWidth: parent.columns === 1
          }
          PageText {
            controller: page.controller
            color: resource.dataRow.apps.length ? page.controller.controlPrimaryText : page.controller.controlSecondaryText
            text: resource.dataRow.apps.join("\n") || (resource.dataRow.available ? "No activity detected" : "Monitoring unavailable")
          }
        }
        SettingsButton {
          visible: resource.dataRow.icon === "mic"
          controller: page.controller
          text: "Sound"
          description: "Open microphone settings"
          onClicked: page.settingsWindow.showSetting("audio", "microphone")
        }
      }
    }
    PageText {
      controller: page.controller
      font.pixelSize: Design.typography.body
      color: page.controller.controlSecondaryText
      text: "Only identifiable PipeWire streams appear here. Direct X11 capture and some sharing tools are invisible."
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.capture
    title: "Recording history"
    iconName: "clock"
    PageText {
      controller: page.controller
      text: "Up to 100 local events with app names and times while Quickshell runs. Turning this off erases saved history."
    }
    SettingsChoice {
      controller: page.controller
      Layout.fillWidth: true
      Accessible.name: "Keep recording history"
      model: ["Off", "1 day", "7 days", "30 days"]
      currentIndex: [0, 1, 7, 30].indexOf(page.capture?.days ?? 0)
      onActivated: index => page.capture.setDays([0, 1, 7, 30][index])
    }
    SettingsButton {
      controller: page.controller
      visible: !!page.capture?.events.length
      text: "Clear saved history"
      destructive: true
      onClicked: page.capture.save([])
    }
    PageText {
      controller: page.controller
      visible: !!page.capture?.days
      text: page.capture?.events.map(event => Qt.formatDateTime(new Date(event.time), "ddd d MMM HH:mm:ss")
        + " · " + event.text).join("\n") || "No saved activity."
    }
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    title: "This visit"
    summary: page.events.length === 1 ? "1 snapshot" : page.events.length + " snapshots"
    iconName: "clock"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    PageText { controller: page.controller; text: page.events.join("\n\n") || "No changes observed." }
  }
}

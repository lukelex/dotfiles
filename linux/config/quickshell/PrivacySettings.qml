pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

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
  Repeater {
    model: page.activity
    delegate: SettingsSection {
      id: resource
      required property var modelData
      controller: page.controller
      Layout.fillWidth: true
      title: modelData.label
      iconName: modelData.icon
      PageText {
        controller: page.controller
        text: resource.modelData.apps.join("\n") || (resource.modelData.available ? "No activity detected" : "Monitoring unavailable")
      }
      SettingsButton {
        visible: resource.modelData.icon === "mic"
        controller: page.controller
        text: "Open sound settings"
        onClicked: page.settingsWindow.navigate("audio")
      }
    }
  }
  PageText {
    controller: page.controller
    color: page.controller.controlSecondaryText
    text: "Only identifiable PipeWire screen streams are shown. Direct X11 capture and some sharing tools are not visible."
  }
  SettingsSection {
    controller: page.controller
    Layout.fillWidth: true
    visible: !!page.capture
    title: "Recording history"
    iconName: "clock"
    PageText {
      controller: page.controller
      text: "Save up to 100 activity changes locally while Quickshell runs, including app names and times. Turning this off erases saved history."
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
    title: "Activity while this page is open"
    iconName: "clock"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    PageText { controller: page.controller; text: page.events.join("\n\n") || "No changes observed." }
  }
}

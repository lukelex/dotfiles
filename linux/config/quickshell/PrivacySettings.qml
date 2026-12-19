pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire

DesktopPage {
  id: page
  readonly property var mic: controller.audioService
  readonly property var camera: controller.webcamService
  readonly property var shares: Pipewire.linkGroups.values.filter(group => {
    const props = group.source?.properties ?? {}
    return group.state === PwLinkState.Active && (props["media.role"] === "Screen"
      || props["media.category"] === "Screen" || /screencast|screen.cast/i.test(group.source?.name ?? ""))
  })
  PwObjectTracker {
    objects: page.shares.concat(page.shares.map(group => group.target))
  }
  readonly property var activity: [
    { label: "Microphone", icon: "mic", available: mic?.monitoringAvailable,
      apps: (mic?.recordingApplications ?? []).map(app => app.name + (app.muted ? " · muted" : "")) },
    { label: "Camera", icon: "webcam", available: camera?.monitoringAvailable,
      apps: camera?.recordingApplications ?? [] },
    { label: "Screen sharing", icon: "monitor", available: Pipewire.ready,
      apps: shares.map(group => group.target?.properties?.["application.name"] || group.target?.name || "Unknown application") }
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
    title: "Activity while this page is open"
    iconName: "clock"
    collapsible: true
    expanded: false
    onToggled: expanded = !expanded
    PageText { controller: page.controller; text: page.events.join("\n\n") || "No changes observed." }
  }
}

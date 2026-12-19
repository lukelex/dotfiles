pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "DesignTokens.js" as Design

ColumnLayout {
  id: test
  required property var controller
  required property var device
  readonly property var audio: controller.audioService
  readonly property var source: audio.defaultMicrophone
  readonly property bool muted: !!device?.muted || !!source?.audio?.muted
  readonly property bool available: visible && !audio.busy && !muted && !!source?.ready
    && !!device && source.name === device.name && device.name === audio.defaultSource
  property bool testing: false
  onAvailableChanged: if (!available) testing = false
  onSourceChanged: testing = false
  readonly property string identity: device?.token ?? ""
  onIdentityChanged: testing = false
  spacing: Design.spacing.small

  PwNodePeakMonitor {
    id: monitor
    enabled: test.testing && test.available
    node: enabled ? test.source : null
  }
  readonly property real db: testing && monitor.peak > 0 ? Math.max(-60, 20 * Math.log10(monitor.peak)) : -60
  RowLayout {
    Layout.fillWidth: true
    SettingsButton {
      controller: test.controller
      text: test.testing ? "Stop test" : "Test microphone"
      enabled: test.available
      onClicked: test.testing = !test.testing
    }
    Text {
      Layout.fillWidth: true
      horizontalAlignment: Text.AlignRight
      wrapMode: Text.Wrap
      text: test.muted ? "Muted" : !test.available ? "Meter unavailable"
        : !test.testing ? "" : test.db <= -60 ? "No signal" : test.db.toFixed(1) + " dBFS"
      font.family: test.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: test.controller.controlSecondaryText
    }
  }
  Rectangle {
    Layout.fillWidth: true
    implicitHeight: 8
    radius: 4
    color: test.controller.controlSliderTrack
    Accessible.role: Accessible.ProgressBar
    Accessible.name: "Microphone input level"
    Accessible.description: test.testing ? Math.round(test.db) + " dBFS" : "Test stopped"
    Rectangle {
      height: parent.height
      width: parent.width * Math.min(1, (test.db + 60) / 60)
      radius: 4
      color: test.db >= -3 ? test.controller.controlWarningText : test.controller.controlActiveIcon
    }
  }
}

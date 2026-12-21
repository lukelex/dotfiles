pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "DesignTokens.js" as Design

ColumnLayout {
  id: test
  required property var controller
  required property var device
  readonly property bool stereo: ["front-left", "front-right"].every(name => device?.channels.some(c => c.name === name))
  readonly property string identity: device?.token ?? ""
  readonly property bool available: visible && !!identity && !device.muted && device.volume > 0
    && !controller.audioService.busy && device.name === controller.audioService.defaultSink
  property string channel: ""
  property string error: ""
  function stop() {
    channel = ""
    error = ""
    tone.cancel()
    playback.running = false
  }
  onIdentityChanged: stop()
  onAvailableChanged: if (!available) stop()
  BackendAction {
    id: tone
    backend: test.controller.preferences?.backend ?? null
    onFinished: (code, text, error) => {
      if (code && test.channel) test.error = code === 124 ? "Speaker test timed out." : "Could not play the test tone. Check the selected output."
      test.channel = ""
    }
  }
  Process {
    id: playback
    onExited: (code, status) => {
      if ((code || status) && test.channel) test.error = "Could not play the test tone. Check the selected output."
      test.channel = ""
    }
  }
  Timer {
    running: playback.running
    interval: 4000
    onTriggered: { test.stop(); test.error = "Speaker test timed out." }
  }
  RowLayout {
    Repeater {
      model: test.stereo ? ["left", "right"] : ["mono"]
      delegate: SettingsButton {
        required property string modelData
        controller: test.controller
        enabled: test.available && !playback.running && !tone.running
        text: modelData === "mono" ? "Test output" : "Test " + modelData
        description: text + " with a short tone"
        onClicked: {
          test.error = ""
          test.channel = modelData
          if (tone.run(["speaker-test", test.device.name, modelData], 4)) return
          playback.command = Quickshell.env("QS_BACKEND") === "rust"
            ? [Quickshell.shellPath("backend/target/release/qs-backend"), "speaker-test", test.device.name, modelData]
            : ["python3", Quickshell.shellPath("speaker-test.py"), test.device.name, modelData]
          playback.running = true
        }
      }
    }
  }
  Text {
    Layout.fillWidth: true
    visible: !!text
    text: test.error || (test.channel ? "Playing " + test.channel + " test tone…"
      : test.device?.muted || test.device?.volume === 0 ? "Unmute and raise the volume to test." : "")
    font.family: test.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: test.error ? test.controller.controlWarningText : test.controller.controlSecondaryText
    wrapMode: Text.Wrap
  }
}

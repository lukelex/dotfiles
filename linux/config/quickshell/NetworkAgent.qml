pragma ComponentBehavior: Bound

import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

// The agent and its private reply pipe must have the same lifetime as the UI.
FloatingWindow {
  id: dialog
  required property var controller
  property var request: null
  title: "Quickshell Network Authentication"
  color: controller.controlBackground
  implicitWidth: 400
  implicitHeight: body.implicitHeight + 2 * Design.panel.padding
  visible: false

  function dismiss() {
    request = null
    password.clear()
    visible = false
  }
  function answer(submit) {
    if (!request || !agent.running) return
    agent.write(JSON.stringify({id: request.id, secret: submit ? password.text : null}) + "\n")
    dismiss()
  }
  onVisibleChanged: {
    if (!visible && request) answer(false)
  }
  Shortcut { sequence: "Escape"; onActivated: dialog.answer(false) }
  Process {
    id: agent
    command: [Quickshell.shellPath("backend/target/release/qs-backend"), "network-agent"]
    stdinEnabled: true
    running: true
    onExited: {
      dialog.dismiss()
      restart.restart()
    }
    stdout: SplitParser {
      onRead: line => {
        let event
        try { event = JSON.parse(line) } catch (_) { return }
        if (event.closed) {
          if (event.closed === dialog.request?.id) dialog.dismiss()
          return
        }
        if (!event.id || dialog.request) return
        dialog.request = event
        dialog.visible = true
        password.forceActiveFocus()
      }
    }
  }
  Timer {
    id: restart
    interval: 5000
    onTriggered: agent.running = true
  }
  ColumnLayout {
    id: body
    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Design.panel.padding }
    spacing: Design.spacing.small
    PageText {
      controller: dialog.controller
      font.bold: true
      text: dialog.request?.group === "vpn" ? "VPN sign-in"
        : dialog.request?.group === "802-1x" ? "802.1X sign-in" : "Wi-Fi sign-in"
    }
    PageText {
      controller: dialog.controller
      maximumLineCount: 3
      elide: Text.ElideRight
      text: dialog.request?.label ?? ""
    }
    PageText {
      controller: dialog.controller
      visible: !!dialog.request?.retry
      text: "The network needs a new password. Check your credentials and try again."
    }
    SettingsTextField {
      id: password
      Layout.fillWidth: true
      controller: dialog.controller
      echoMode: TextInput.Password
      inputMethodHints: Qt.ImhSensitiveData | Qt.ImhNoPredictiveText | Qt.ImhHiddenText
      maximumLength: dialog.request?.key === "psk" ? 64 : 1024
      placeholderText: ["private-key-password", "cert-pass"].includes(dialog.request?.key)
        ? "Private key password" : "Password"
      Accessible.name: placeholderText
      onAccepted: { if (submit.enabled) dialog.answer(true) }
    }
    RowLayout {
      Layout.alignment: Qt.AlignRight
      SettingsButton {
        controller: dialog.controller
        text: "Cancel"
        onClicked: dialog.answer(false)
      }
      SettingsButton {
        id: submit
        controller: dialog.controller
        text: "Connect"
        enabled: !!dialog.request && password.text.length > 0
        onClicked: dialog.answer(true)
      }
    }
  }
}

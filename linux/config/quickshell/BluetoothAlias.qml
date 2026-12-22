pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

ColumnLayout {
  id: editor
  required property var controller
  required property var device
  property var target: null
  property string expected: ""
  property string error: ""
  signal done()
  spacing: 8
  Component.onCompleted: {
    target = device
    field.text = device?.name || ""
    field.forceActiveFocus()
    field.selectAll()
  }
  Connections {
    target: editor.target
    function onNameChanged() {
      if (editor.expected && editor.target?.name === editor.expected) {
        timeout.stop()
        editor.done()
      }
    }
  }
  Timer {
    id: timeout
    interval: 5000
    onTriggered: {
      editor.expected = ""
      editor.error = "Couldn’t confirm the new name. Check Bluetooth and try again."
    }
  }
  SettingsTextField {
    id: field
    controller: editor.controller
    Layout.fillWidth: true
    maximumLength: 120
    enabled: !timeout.running
    Accessible.name: "Bluetooth device name on this computer"
    onAccepted: if (save.enabled) save.clicked()
  }
  Text {
    Layout.fillWidth: true
    text: editor.error || "Other apps on this computer will also use this name."
    color: editor.error ? editor.controller.controlWarningText : editor.controller.controlSecondaryText
    font.family: editor.controller.fontFamily
    font.pixelSize: 12
    wrapMode: Text.Wrap
  }
  Flow {
    Layout.fillWidth: true
    spacing: 6
    SettingsButton {
      id: save
      controller: editor.controller
      text: timeout.running ? "Saving…" : "Save name"
      enabled: !timeout.running && !!editor.target && editor.device === editor.target
        && !!field.text.trim() && field.text.trim() !== editor.target.name
        && !/[\u0000-\u001f\u007f]/.test(field.text)
      onClicked: {
        editor.error = ""
        editor.expected = field.text.trim()
        timeout.start()
        editor.target.name = editor.expected
      }
    }
    SettingsButton {
      controller: editor.controller
      text: "Use original name"
      visible: !!editor.target?.deviceName
      enabled: !timeout.running
      onClicked: field.text = editor.target.deviceName
    }
    SettingsButton {
      controller: editor.controller
      text: "Cancel"
      enabled: !timeout.running
      onClicked: editor.done()
    }
  }
}

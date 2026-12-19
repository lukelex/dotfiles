pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

ColumnLayout {
  id: test
  required property var controller
  required property bool keyboard
  component Caption: Text {
    Layout.fillWidth: true
    font.family: test.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: test.controller.controlSecondaryText
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
  }
  SettingsTextField {
    id: field
    visible: test.keyboard
    Layout.fillWidth: true
    controller: test.controller
    placeholderText: "Hold a key to test repeat speed"
    Accessible.name: "Test keyboard input"
    property string lastKey: ""
    property int repeats: 0
    Keys.onPressed: event => {
      if (event.isAutoRepeat) repeats++
      else {
        repeats = 0
        lastKey = event.text.trim() || "Key " + event.key
      }
      event.accepted = false
    }
    onActiveFocusChanged: if (!activeFocus) {
      clear()
      lastKey = ""
      repeats = 0
    }
  }
  Caption {
    visible: test.keyboard && field.lastKey !== ""
    text: "Last key: " + field.lastKey + " · Repeats: " + field.repeats
  }
  Rectangle {
    id: pad
    visible: !test.keyboard
    Layout.fillWidth: true
    implicitHeight: Math.max(64, hint.implicitHeight + 16)
    radius: Design.radius.control
    color: mouse.containsMouse ? test.controller.controlHover : test.controller.controlBackground
    property string result: ""
    Caption {
      id: hint
      anchors.centerIn: parent
      width: parent.width - 16
      horizontalAlignment: Text.AlignHCenter
      text: pad.result || "Click, double-click or scroll here"
    }
    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
      onClicked: event => pad.result = event.button === Qt.LeftButton ? "Left click"
        : event.button === Qt.RightButton ? "Right click" : "Middle click"
      onDoubleClicked: pad.result = "Double-click detected"
      onWheel: event => {
        const delta = event.angleDelta
        pad.result = Math.abs(delta.y) >= Math.abs(delta.x) ? (delta.y > 0 ? "Scroll up" : "Scroll down")
          : delta.x > 0 ? "Scroll left" : "Scroll right"
      }
      onExited: pad.result = ""
    }
  }
}

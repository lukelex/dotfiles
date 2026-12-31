pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var settingsWindow
  readonly property var controller: settingsWindow.controller
  readonly property var service: controller.gamepadService
  readonly property var devices: service?.devices ?? []
  readonly property string identities: devices.map(pad => pad.id).join(",")
  property var samples: ({})
  spacing: Design.spacing.section

  onIdentitiesChanged: {
    samples = ({})
    if (tester?.generation && tester.wanted) tester.request({})
  }
  BackendChannel {
    id: tester
    backend: page.controller.preferences?.backend ?? null
    module: "gamepad-test"
    active: page.settingsWindow.visible && page.settingsWindow.section === "gamepads"
      && page.devices.length > 0
    onInterrupted: page.samples = ({})
    onReceived: message => {
      if (!page.devices.some(device => device.id === message.id)) return
      const next = Object.assign({}, page.samples)
      next[message.id] = message.sample ?? message
      page.samples = next
    }
  }

  component Label: PageText {
    controller: page.controller
    color: page.controller.controlSecondaryText
  }
  component Fact: GridLayout {
    id: fact
    required property string label
    required property string value
    property bool low: false
    visible: value.length > 0
    Layout.fillWidth: true
    columns: width < 330 ? 1 : 2
    rowSpacing: Design.spacing.tight
    Label {
      text: fact.label
      Layout.fillWidth: false
      Layout.preferredWidth: 120
    }
    TextEdit {
      Layout.fillWidth: true
      readOnly: true
      selectByMouse: true
      text: fact.value
      Accessible.name: fact.label + ": " + text
      textFormat: TextEdit.PlainText
      wrapMode: TextEdit.Wrap
      color: fact.low ? page.controller.controlWarningText : page.controller.controlPrimaryText
      font.family: page.controller.fontFamily
      font.pixelSize: Design.settings.label
    }
  }
  SettingsSection {
    Layout.fillWidth: true
    visible: !page.devices.length
    controller: page.controller
    title: "Connected gamepads"
    iconName: "gamepad-2"
    Label {
      text: page.service?.available ? "No gamepads connected. Plug in a controller or pair one over Bluetooth."
        : "Gamepad information unavailable."
    }
  }
  Connections {
    target: page.settingsWindow
    ignoreUnknownSignals: true
    function onRevealField(key) {
      if (!key.startsWith("pad:") || page.settingsWindow.section !== "gamepads") return
      const index = page.devices.findIndex(pad => String(pad.id) === key.slice(4))
      if (index >= 0 && cards.itemAt(index)) page.settingsWindow.revealRow(cards.itemAt(index))
    }
  }
  Repeater {
    id: cards
    model: page.devices.length
    delegate: SettingsSection {
      id: card
      required property int index
      readonly property var pad: page.devices[index] ?? ({ name: "", percentage: null })
      readonly property var sample: page.samples[pad.id]
      readonly property var axes: sample?.axes ?? []
      readonly property var buttons: sample?.buttons ?? []
      Layout.fillWidth: true
      controller: page.controller
      title: pad.name
      iconName: "gamepad-2"
      Fact { label: "Connection"; value: card.pad.connection ?? "" }
      Fact {
        label: "Battery"
        low: Design.batteryLow(card.pad.percentage, card.pad.charging)
        value: card.pad.percentage === null
          ? (card.pad.charging ? "Charging" : "Unavailable")
          : card.pad.percentage + "%" + (card.pad.charging ? " · Charging" : low ? " · Low" : "")
      }
      SettingsButton {
        id: details
        controller: page.controller
        visible: !!card.pad.manufacturer || !!card.pad.hardwareId || !!card.axes.length
        quiet: true
        checkable: true
        iconName: checked ? "chevrons-down-up" : "info"
        text: checked ? "Hide details" : "Device & axis details"
      }
      Fact { label: "Manufacturer"; value: details.checked ? card.pad.manufacturer ?? "" : "" }
      Fact { label: "Hardware ID"; value: details.checked ? card.pad.hardwareId ?? "" : "" }
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: 1
        color: page.controller.controlSurfaceBorder
      }
      PageText {
        controller: page.controller
        font.bold: true
        text: "Live input test"
      }
      Label {
        text: card.sample?.error ?? (!tester.wanted ? "Input testing unavailable."
          : !card.sample ? "Waiting for controller…"
          : !card.buttons.length && !card.axes.length ? "No supported inputs reported."
          : "Press buttons and move the controls to check their response.")
      }
      Flow {
        Layout.fillWidth: true
        visible: card.buttons.length > 0
        spacing: Design.spacing.tight
        Repeater {
          model: card.buttons.length
          delegate: Rectangle {
            id: key
            required property int index
            readonly property var button: card.buttons[index]
            implicitWidth: keyText.implicitWidth + 16
            implicitHeight: keyText.implicitHeight + 10
            radius: Design.radius.control
            color: button.pressed ? page.controller.controlActiveIcon : page.controller.controlBackground
            Accessible.role: Accessible.StaticText
            Accessible.name: button.name + (button.pressed ? " pressed" : " released")
            Text {
              id: keyText
              anchors.centerIn: parent
              text: key.button.name
              font.family: page.controller.fontFamily
              font.pixelSize: Design.typography.caption
              color: key.button.pressed ? page.controller.controlBackground : page.controller.controlPrimaryText
            }
          }
        }
      }
      Repeater {
        model: card.axes.length
        delegate: GridLayout {
          id: axis
          required property int index
          readonly property var reading: card.axes[index]
          readonly property real range: reading.max - reading.min
          Layout.fillWidth: true
          columns: width < 340 ? 1 : 2
          rowSpacing: Design.spacing.tight
          Label {
            text: axis.reading.name
            Layout.fillWidth: false
            Layout.preferredWidth: 120
          }
          RowLayout {
            Layout.fillWidth: true
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: 6
              radius: 3
              visible: axis.range > 0
              color: page.controller.controlSurfaceBorder
              Rectangle {
                height: parent.height
                radius: parent.radius
                width: parent.width * Math.max(0, Math.min(1,
                  (axis.reading.value - axis.reading.min) / (axis.range || 1)))
                color: page.controller.controlActiveIcon
              }
            }
            Label {
              Layout.fillWidth: false
              Layout.minimumWidth: 102
              horizontalAlignment: Text.AlignRight
              text: axis.reading.value + (details.checked ? "  (" + axis.reading.min + "…" + axis.reading.max + ")" : "")
              Accessible.name: axis.reading.name + ": " + text
            }
          }
        }
      }
    }
  }
}

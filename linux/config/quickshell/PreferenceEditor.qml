pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design
import "SettingsInput.js" as Input
import "SettingsRegistry.js" as Registry

ColumnLayout {
  id: preferenceRow
  required property var settingsWindow
  required property var history
  TapHandler {
    acceptedButtons: Qt.RightButton
    onTapped: actions.popup()
  }
  Keys.onMenuPressed: actions.popup()
  Controls.Menu {
    id: actions
    Controls.MenuItem {
      text: "Copy preference key"
      onTriggered: Quickshell.clipboardText = preferenceRow.modelData.key
    }
    Controls.MenuItem {
      text: "Reset to default"
      enabled: preferenceRow.modified
      onTriggered: preferenceRow.history.edit(preferenceRow.modelData, preferenceRow.modelData.resetValue)
    }
  }
  Connections {
    target: preferenceRow.settingsWindow
    function onRevealField(key) {
      if (key === preferenceRow.modelData.key) preferenceRow.settingsWindow.revealRow(preferenceRow)
    }
  }
  required property var modelData
  readonly property var currentValue: preferenceRow.settingsWindow.controller.preferences.value(modelData.key, "")
  readonly property bool duration: modelData.key.startsWith("idle.") && modelData.kind === "number"
  function durationLabel(seconds) {
    if (seconds === 0) return "Never"
    if (seconds % 60) return seconds + (seconds === 1 ? " second" : " seconds")
    if (seconds % 3600) return seconds / 60 + (seconds === 60 ? " minute" : " minutes")
    return seconds / 3600 + (seconds === 3600 ? " hour" : " hours")
  }
  readonly property string unit: modelData.kind === "number" ? (modelData.label.match(/\((%|ms|K|seconds|MiB)\)$/)?.[1] ?? "") : ""
  readonly property string help: Registry.help[modelData.key] ?? ""
  readonly property bool modified: modelData.resetValue !== undefined && currentValue !== modelData.resetValue
  Keys.onPressed: event => {
    if (event.key === Qt.Key_R && event.modifiers === (Qt.ControlModifier | Qt.ShiftModifier) && modified && enabled) {
      event.accepted = true
      preferenceRow.history.edit(modelData, modelData.resetValue)
    }
  }
  property string problem: ""
  readonly property string dependency: modelData.key === "lockScreen.showMediaArtwork"
    && !preferenceRow.settingsWindow.controller.preferences.value("lockScreen.showMedia", true) ? "Enable media title and artist to show artwork."
    : modelData.key === "connectivity.bluetoothBatteryThreshold"
      && !preferenceRow.settingsWindow.controller.preferences.value("connectivity.bluetoothBatteryAlerts", true) ? "Enable Bluetooth battery alerts to change this level." : ""
  function submit(text, unit = 1) {
    problem = Input.validate(modelData, text, preferenceRow.settingsWindow.controller.preferences.data, unit)
    if (problem) return false
    const value = modelData.kind === "number" ? Number(text) * unit : text.trim()
    if (value !== currentValue) preferenceRow.history.edit(modelData, value)
    return true
  }
  onCurrentValueChanged: problem = ""
  readonly property var rangeLabels: Registry.ranges[modelData.key]
  Layout.fillWidth: true
  spacing: 6
  enabled: preferenceRow.settingsWindow.controller.preferences.ready && !preferenceRow.settingsWindow.controller.preferences.busy && !dependency
  Loader {
    Layout.fillWidth: true
    active: preferenceRow.modelData.kind === "boolean"
    visible: active
    focus: true
    sourceComponent: Toggle {
      text: preferenceRow.modelData.label
      checked: preferenceRow.currentValue === true
      description: preferenceRow.help || (preferenceRow.modelData.key === "desktop.hoverPreviews"
        ? "Calendar, connectivity, audio, reviews and Control Center. Notification history and privacy indicators remain available on hover."
        : preferenceRow.modelData.key === "display.linkBrightness" ? "When setting laptop brightness, also set keyboard and DDC-capable external displays to the same percentage. Enabling this does not immediately change any device."
        : preferenceRow.modelData.key === "connectivity.bluetoothBatteryAlerts" ? "Warn once per battery at or below the threshold. Charging and outdated readings are skipped. Reconnecting or charging above the threshold resets the warning."
        : preferenceRow.settingsWindow.section === "lockScreen" ? "Changes apply on the next lock. Hiding a widget removes its label or image and stops its helper from running. Authentication, date/time and explicit locking are unchanged."
        : preferenceRow.settingsWindow.section === "connectivity" ? "Only offers a stronger saved network on the same adapter. Clicking Switch rechecks your current preferences and network availability." : "")
      onClicked: preferenceRow.history.edit(preferenceRow.modelData, !preferenceRow.currentValue)
    }
  }
  Loader {
    Layout.fillWidth: true
    active: preferenceRow.duration
    visible: active
    focus: true
    sourceComponent: ColumnLayout {
      id: durationEditor
      readonly property var field: preferenceRow.modelData
      readonly property string label: field.label.split(" (")[0]
      readonly property int unit: field.key === "idle.x11LockSeconds" ? 60 : 1
      readonly property var presets: [0, 30, 60, 120, 300, 600, 900, 1200, 1800, 3600, 7200]
        .filter(seconds => seconds >= field.values[0] && seconds <= field.values[1])
      property bool editingCustom: false
      readonly property bool custom: editingCustom || !presets.includes(preferenceRow.currentValue)
      SettingsGrid {
        id: durationGrid
        Layout.fillWidth: true
        Label { text: durationEditor.label; Layout.fillWidth: true }
        Choice {
          Layout.alignment: Qt.AlignRight
          Layout.fillWidth: !durationGrid.inlineEditors
          Accessible.name: durationEditor.label
          model: durationEditor.presets.map(seconds => ({
            value: seconds,
            label: preferenceRow.durationLabel(seconds)
          })).concat([{ value: -1, label: "Custom…" }])
          selectedValue: durationEditor.custom ? -1 : preferenceRow.currentValue
          onChosen: value => {
            preferenceRow.problem = ""
            durationEditor.editingCustom = value === -1
            if (value === -1) customDelay.forceActiveFocus()
            else if (value !== preferenceRow.currentValue)
              preferenceRow.history.edit(durationEditor.field, value)
          }
        }
      }
      RowLayout {
        visible: durationEditor.custom
        Layout.alignment: Qt.AlignRight
        SettingsTextField {
          id: customDelay
          invalid: !!preferenceRow.problem
          controller: preferenceRow.settingsWindow.controller
          Layout.preferredWidth: 96
          Accessible.name: durationEditor.label + " in " + delayUnit.text
          text: String(preferenceRow.currentValue / durationEditor.unit)
          onTextEdited: preferenceRow.problem = ""
          onEditingFinished: {
            if (preferenceRow.submit(text, durationEditor.unit))
              text = Qt.binding(() => String(preferenceRow.currentValue / durationEditor.unit))
          }
        }
        Label { id: delayUnit; text: durationEditor.unit === 60 ? "minutes" : "seconds" }
      }
    }
  }
  Loader {
    Layout.fillWidth: true
    active: preferenceRow.modelData.kind !== "boolean" && !preferenceRow.duration
    visible: active
    focus: true
    sourceComponent: GridLayout {
      id: fieldLayout
      readonly property bool density: preferenceRow.modelData.key === "desktop.density"
      readonly property real editorWidth: density ? 244 : preferenceRow.modelData.kind === "choice"
        ? Math.max(140, selectedMetrics.advanceWidth + 56,
          ...preferenceRow.modelData.values.map(value => fieldMetrics.advanceWidth(labelFor(value)) + 56))
        : preferenceRow.modelData.kind === "number"
        ? Math.max(112, ...preferenceRow.modelData.values.map(value => fieldMetrics.advanceWidth(String(value) + preferenceRow.unit) + 36))
        : Math.max(180, fieldMetrics.advanceWidth(String(preferenceRow.currentValue)) + 28)
      readonly property bool inlineEditor: width >= Math.ceil(labelMetrics.advanceWidth(preferenceRow.modelData.label)) + Math.ceil(editorWidth) + columnSpacing
      FontMetrics { id: labelMetrics; font.family: preferenceRow.settingsWindow.controller.fontFamily; font.pixelSize: Design.settings.label }
      columns: inlineEditor ? 2 : 1
      columnSpacing: 16
      rowSpacing: 6
      FontMetrics {
        id: fieldMetrics
        font.family: preferenceRow.settingsWindow.controller.fontFamily
        font.pixelSize: 12
      }
      TextMetrics {
        id: selectedMetrics
        font: fieldMetrics.font
        text: preferenceRow.modelData.kind === "choice" ? fieldLayout.labelFor(preferenceRow.currentValue) : ""
      }
      Label {
        Layout.fillWidth: true
        text: preferenceRow.unit ? preferenceRow.modelData.label.split(" (")[0] : preferenceRow.modelData.label
        font.pixelSize: Design.settings.label
      }
      function labelFor(value) { return preferenceRow.choiceLabel(value) }
      Loader {
        Layout.fillWidth: !fieldLayout.inlineEditor
        Layout.minimumWidth: fieldLayout.inlineEditor ? Math.ceil(fieldLayout.editorWidth) : 0
        Layout.preferredWidth: fieldLayout.inlineEditor ? fieldLayout.editorWidth : -1
        Layout.alignment: Qt.AlignRight
        focus: true
        sourceComponent: fieldLayout.density ? densityEditor : preferenceRow.modelData.kind === "choice" ? choiceEditor : textEditor
      }
      Component {
        id: densityEditor
        RowLayout {
          spacing: Design.spacing.tight
          Repeater {
            model: preferenceRow.modelData.values
            delegate: SoundButton {
              required property string modelData
              Layout.fillWidth: true
              Layout.preferredWidth: 1
              text: fieldLayout.labelFor(modelData)
              primary: modelData === preferenceRow.currentValue
              Accessible.role: Accessible.RadioButton
              Accessible.checked: primary
              onClicked: if (!primary) preferenceRow.history.edit(preferenceRow.modelData, modelData)
            }
          }
        }
      }
      Component {
        id: choiceEditor
        Choice {
          model: preferenceRow.modelData.values.map(value => ({ label: fieldLayout.labelFor(value), value }))
          selectedValue: preferenceRow.currentValue
          Accessible.name: preferenceRow.modelData.label
          onChosen: value => preferenceRow.history.edit(preferenceRow.modelData, value)
        }
      }
      Component {
        id: textEditor
        SettingsTextField {
          unit: preferenceRow.unit
          invalid: !!preferenceRow.problem
          Accessible.description: preferenceRow.problem
          controller: preferenceRow.settingsWindow.controller
          text: String(preferenceRow.currentValue)
          color: preferenceRow.settingsWindow.controller.controlPrimaryText
          selectionColor: preferenceRow.settingsWindow.controller.controlActive
          selectedTextColor: preferenceRow.settingsWindow.controller.controlPrimaryText
          font.family: preferenceRow.settingsWindow.controller.fontFamily
          font.pixelSize: 12
          Accessible.name: preferenceRow.modelData.label
          onTextEdited: preferenceRow.problem = ""
          onEditingFinished: {
            if (preferenceRow.submit(text))
              text = Qt.binding(() => String(preferenceRow.currentValue))
          }
        }
      }
    }
  }
  Loader {
    Layout.fillWidth: true
    active: !!preferenceRow.rangeLabels
    visible: active
    focus: true
    sourceComponent: ColumnLayout {
      spacing: Design.spacing.tight
      RowLayout {
        Label { text: preferenceRow.rangeLabels[0]; color: preferenceRow.settingsWindow.controller.controlSecondaryText }
        Label {
          Layout.fillWidth: true
          horizontalAlignment: Text.AlignHCenter
          text: adjustment.pressed ? String(adjustment.rounded) : ""
        }
        Label { text: preferenceRow.rangeLabels[1]; color: preferenceRow.settingsWindow.controller.controlSecondaryText }
      }
      Controls.Slider {
      id: adjustment
      Layout.fillWidth: true
      from: preferenceRow.modelData.values[0]
      to: preferenceRow.modelData.values[1]
      stepSize: preferenceRow.rangeLabels[2]
      snapMode: Controls.Slider.SnapAlways
      value: Number(preferenceRow.currentValue)
      readonly property real rounded: Number(value.toFixed(2))
      Accessible.name: preferenceRow.modelData.label
      Accessible.description: rounded + " " + preferenceRow.unit + ". Range: " + from + " to " + to
      property bool edited: false
      function commit() {
        if (edited && visible && enabled && rounded !== preferenceRow.currentValue)
          preferenceRow.history.edit(preferenceRow.modelData, rounded)
        edited = false
      }
      onPressedChanged: {
        if (!pressed) commit()
      }
      onMoved: {
        edited = true
        if (!pressed) commit()
      }
      background: Rectangle {
        x: adjustment.leftPadding
        y: adjustment.topPadding + adjustment.availableHeight / 2 - height / 2
        width: adjustment.availableWidth
        height: 6
        radius: 3
        color: preferenceRow.settingsWindow.controller.controlSliderTrack
        Rectangle {
          width: adjustment.visualPosition * parent.width
          height: parent.height
          radius: 3
          color: preferenceRow.settingsWindow.controller.controlActiveIcon
        }
      }
      handle: Rectangle {
        x: adjustment.leftPadding + adjustment.visualPosition * (adjustment.availableWidth - width)
        y: adjustment.topPadding + adjustment.availableHeight / 2 - height / 2
        implicitWidth: 18
        implicitHeight: 18
        radius: 9
        color: preferenceRow.settingsWindow.controller.controlPrimaryText
        border.width: adjustment.activeFocus ? 2 : 0
        border.color: preferenceRow.settingsWindow.controller.controlActiveIcon
      }
      }
    }
  }
  Label {
    Layout.fillWidth: true
    text: preferenceRow.problem || preferenceRow.dependency || preferenceRow.help
    visible: !!text
    color: preferenceRow.problem ? preferenceRow.settingsWindow.controller.controlWarningText : preferenceRow.settingsWindow.controller.controlSecondaryText
  }
  function choiceLabel(value) {
    const labels = {
      automatic: "Automatic (IP location)", fixed: "Fixed city",
      metric: "Celsius · metres/second", imperial: "Fahrenheit · miles/hour",
      flat: "Off (flat)", adaptive: "Adaptive", comfortable: "Comfortable", compact: "Compact",
      random: "Random from folder", restore: "Restore saved image",
      "24": "24-hour", "12": "12-hour", "0": "Sunday", "1": "Monday"
    }
    return modelData.key === "clock.dateFormat"
      ? Qt.formatDate(new Date(preferenceRow.sampleDay), String(value)) : labels[String(value)] || String(value)
  }
  // Rebuild date choices only when the day changes, keeping an open menu stable.
  readonly property double sampleDay: modelData.key === "clock.dateFormat"
    ? new Date(settingsWindow.controller.currentDate).setHours(12, 0, 0, 0) : 0
  Loader {
    Layout.alignment: Qt.AlignRight
    active: preferenceRow.modified
    visible: active
    sourceComponent: SoundButton {
      readonly property var value: preferenceRow.modelData.resetValue
      readonly property string target: preferenceRow.duration ? preferenceRow.durationLabel(value)
        : preferenceRow.modelData.kind === "choice" ? preferenceRow.choiceLabel(value)
        : typeof value === "boolean" ? (value ? "On" : "Off") : String(value) + (preferenceRow.unit ? " " + preferenceRow.unit : "")
      implicitHeight: 28
      verticalPadding: 4
      iconName: "refresh-cw"
      text: "Reset to " + target
      description: "Reset " + preferenceRow.modelData.label + " to " + target + " (Ctrl+Shift+R)"
      quiet: true
      onClicked: preferenceRow.history.edit(preferenceRow.modelData, value)
    }
  }
  PreferenceStatus { controller: preferenceRow.settingsWindow.controller; preferences: preferenceRow.settingsWindow.controller.preferences; keys: [preferenceRow.modelData.key] }
  component Label: Text {
    color: preferenceRow.settingsWindow.controller.controlPrimaryText
    font.family: preferenceRow.settingsWindow.controller.fontFamily
    font.pixelSize: 12
    font.underline: activeFocus
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component Toggle: SettingsToggle {
    controller: preferenceRow.settingsWindow.controller
    reduceMotion: preferenceRow.settingsWindow.service?.reduceMotion ?? true
  }

  component SoundButton: SettingsButton {
    controller: preferenceRow.settingsWindow.controller
  }

  component Choice: SettingsChoice {
    id: choice
    controller: preferenceRow.settingsWindow.controller
    property var selectedValue
    signal chosen(var value)
    textRole: "label"
    valueRole: "value"
    currentIndex: model.findIndex(entry => entry.value === selectedValue)
    onActivated: chosen(currentValue)
  }
}

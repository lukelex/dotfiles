pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

ColumnLayout {
  id: editor
  required property var controller
  required property var preferences
  readonly property var levels: ["Low", "Critical", "Urgent", "Final"]
  readonly property var keys: levels.map(name => "power." + name.toLowerCase() + "Threshold")
  readonly property var values: keys.map(key => preferences.value(key, 0))
  readonly property int labelWidth: 112
  readonly property int valueWidth: 42
  readonly property int tip: 9
  spacing: Design.spacing.small

  function reveal(key) {
    for (let i = 0; i < rows.count; ++i) {
      const row = rows.itemAt(i) as WarningLane
      if (row.focusField(key)) return true
    }
    return false
  }

  Item {
    Layout.fillWidth: true
    implicitHeight: lanes.implicitHeight + 12
    Rectangle {
      id: battery
      anchors.fill: parent
      anchors.leftMargin: editor.labelWidth + editor.valueWidth
      anchors.rightMargin: editor.tip
      radius: Design.radius.control
      color: editor.controller.controlBackground
      border.width: 2
      border.color: editor.controller.controlSecondaryText
      Rectangle {
        anchors.left: parent.right
        anchors.verticalCenter: parent.verticalCenter
        width: editor.tip
        height: parent.height / 3
        radius: 3
        color: battery.border.color
      }
    }
    ColumnLayout {
      id: lanes
      anchors.fill: parent
      anchors.topMargin: 6
      anchors.bottomMargin: 6
      spacing: 0
      enabled: editor.preferences.ready && !editor.preferences.busy
      Repeater {
        id: rows
        model: editor.levels
        delegate: WarningLane {}
      }
    }
  }
  component WarningLane: RowLayout {
    id: lane
    required property int index
    required property string modelData
    readonly property string enabledKey: "power." + modelData.toLowerCase() + "WarningEnabled"
    readonly property int saved: editor.values[index]
    readonly property int minimum: index === 3 ? 1 : editor.values[index + 1] + 1
    readonly property int maximum: index === 0 ? 50 : editor.values[index - 1] - 1
    Layout.fillWidth: true
    spacing: 0

    function focusField(key) {
      if (key !== enabledKey && key !== editor.keys[index]) return false
      if (key === enabledKey || !slider.enabled) toggle.forceActiveFocus()
      else slider.forceActiveFocus()
      return true
    }

    SettingsToggle {
      id: toggle
      controller: editor.controller
      Layout.preferredWidth: editor.labelWidth
      text: lane.modelData
      Accessible.name: text + " warning enabled"
      checked: editor.preferences.value(lane.enabledKey, true)
      onClicked: editor.preferences.setValue(lane.enabledKey, checked)
    }
    Text {
      Layout.preferredWidth: editor.valueWidth
      horizontalAlignment: Text.AlignHCenter
      text: lane.saved ? slider.value + "%" : "—"
      color: toggle.checked ? editor.controller.controlPrimaryText : editor.controller.controlSecondaryText
      font.family: editor.controller.fontFamily
      font.pixelSize: Design.settings.label
    }
    LevelSlider {
      id: slider
      objectName: editor.keys[lane.index]
      controller: editor.controller
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      Layout.rightMargin: editor.tip
      padding: 10
      enabled: toggle.checked && lane.saved > 0
      opacity: enabled ? 1 : Design.settings.disabled
      Accessible.name: lane.modelData + " battery threshold (%)"
      from: 0
      to: 50
      stepSize: 1
      snapMode: LevelSlider.SnapAlways
      value: lane.saved
      background: Item {}
      handle: Rectangle {
        implicitWidth: 18
        implicitHeight: 18
        x: slider.leftPadding + slider.visualPosition * (slider.availableWidth - width)
        y: (slider.height - height) / 2
        radius: width / 2
        color: editor.controller.controlSliderFill
        border.width: 2
        border.color: editor.controller.controlBackground
        Rectangle {
          anchors.fill: parent
          anchors.margins: -3
          radius: width / 2
          color: "transparent"
          border.width: 2
          border.color: editor.controller.controlActiveIcon
          visible: slider.activeFocus || slider.hovered || slider.pressed
        }
      }
      Rectangle {
        // Overlapping bands share the battery body, even at adjacent percentages.
        parent: battery
        x: 5
        y: 5
        height: battery.height - 10
        width: slider.handle.x + slider.handle.width / 2 - x
        radius: 4
        color: editor.controller.controlSliderFill
        opacity: slider.enabled ? 0.18 : 0.05
      }
      onMoved: {
        const bounded = Math.max(lane.minimum, Math.min(lane.maximum, value))
        if (bounded !== value) value = bounded
      }
      onPressedChanged: {
        if (pressed) return
        const next = Math.max(lane.minimum, Math.min(lane.maximum, value))
        value = Qt.binding(() => lane.saved)
        if (enabled && next !== lane.saved)
          editor.preferences.setValue(editor.keys[lane.index], next)
      }
    }
  }
  RowLayout {
    Layout.fillWidth: true
    Layout.leftMargin: editor.labelWidth + editor.valueWidth + 8
    Layout.rightMargin: editor.tip + 8
    Repeater {
      model: [0, 25, 50]
      Text {
        required property int modelData
        Layout.fillWidth: true
        horizontalAlignment: modelData === 0 ? Text.AlignLeft : modelData === 50 ? Text.AlignRight : Text.AlignHCenter
        text: modelData + "%"
        font.family: editor.controller.fontFamily
        font.pixelSize: Design.settings.label
        color: editor.controller.controlSecondaryText
      }
    }
  }
  PreferenceStatus {
    controller: editor.controller
    preferences: editor.preferences
    keys: editor.keys.concat(editor.levels.map(name => "power." + name.toLowerCase() + "WarningEnabled"))
  }
}

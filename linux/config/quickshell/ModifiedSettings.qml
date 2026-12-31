pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "SettingsRegistry.js" as Search
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var controller
  required property var sections
  required property var fields
  signal openSetting(string section, string key)
  signal resetSection(string label, var previous, var changes)
  property string reviewing: ""
  onGroupsChanged: reviewing = ""
  readonly property var prefs: controller.preferences
  readonly property var groups: {
    const changed = new Map()
    for (const field of fields) {
      if (field.resetValue === undefined) continue
      const value = prefs.value(field.key, undefined)
      if (value === undefined || value === field.resetValue) continue
      const section = Search.sectionFor(field.key)
      if (!changed.has(section)) changed.set(section, [])
      changed.get(section).push({ field, value })
    }
    return sections.map(entry => {
      const key = entry.key === "monitors" ? "display" : entry.key
      return { key, label: entry.label, icon: entry.icon, rows: changed.get(key) }
    }).filter(group => group.rows)
  }
  spacing: Design.spacing.card

  function format(field, value) {
    if (typeof value === "boolean") return value ? "On" : "Off"
    if (field.key === "clock.firstDay") return value ? "Monday" : "Sunday"
    if (field.key === "clock.hourFormat") return value + "-hour"
    if (field.key.startsWith("idle.") && value === 0) return "Disabled"
    return String(value)
  }
  component Caption: Text {
    Layout.fillWidth: true
    wrapMode: Text.Wrap
    textFormat: Text.PlainText
    font.family: page.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: page.controller.controlSecondaryText
  }
  Caption {
    text: !page.prefs.ready ? "Loading preferences…"
      : !page.groups.length ? "No changes to reset in this session."
      : "Current → Default · Only resettable settings for this session"
  }
  Repeater {
    model: page.groups
    delegate: SettingsSection {
      id: group
      required property var modelData
      readonly property bool confirming: page.reviewing === modelData.key
      Layout.fillWidth: true
      controller: page.controller
      title: modelData.label + " · " + modelData.rows.length
      iconName: modelData.icon
      Repeater {
        model: group.modelData.rows
        delegate: RowLayout {
          id: row
          required property var modelData
          readonly property var field: modelData.field
          Layout.fillWidth: true
          ColumnLayout {
            Layout.fillWidth: true
            Caption { text: row.field.label; color: page.controller.controlPrimaryText }
            Caption {
              text: page.format(row.field, row.modelData.value) + "  →  " + page.format(row.field, row.field.resetValue)
            }
          }
          SettingsButton {
            controller: page.controller
            iconName: "chevron-right"
            quiet: true
            description: "Edit " + row.field.label
            onClicked: page.openSetting(group.modelData.key, row.field.key)
          }
        }
      }
      Caption {
        visible: group.confirming
        text: "Restore the listed defaults for " + group.modelData.label + "?"
        color: page.controller.controlPrimaryText
      }
      RowLayout {
        Layout.alignment: Qt.AlignRight
        enabled: page.prefs.ready && !page.prefs.busy
        SettingsButton {
          controller: page.controller
          visible: !group.confirming
          text: "Reset section…"
          description: "Review defaults for " + group.modelData.label
          onClicked: {
            page.reviewing = group.modelData.key
            cancel.forceActiveFocus()
          }
        }
        SettingsButton {
          id: cancel
          controller: page.controller
          visible: group.confirming
          text: "Cancel"
          onClicked: page.reviewing = ""
        }
        SettingsButton {
          controller: page.controller
          visible: group.confirming
          text: group.modelData.rows.length === 1 ? "Reset 1 setting" : "Reset " + group.modelData.rows.length + " settings"
          destructive: true
          description: text + " in " + group.modelData.label
          onClicked: {
            if (!group.confirming) return
            const previous = {}
            const changes = {}
            for (const row of group.modelData.rows) {
              previous[row.field.key] = row.value
              changes[row.field.key] = row.field.resetValue
            }
            page.reviewing = ""
            page.resetSection(group.modelData.label, previous, changes)
          }
        }
      }
    }
  }
}

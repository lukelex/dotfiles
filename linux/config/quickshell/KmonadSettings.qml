pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import "Kmonad.js" as Kmonad
import "DesignTokens.js" as Design

SettingsSection {
  id: root
  title: "Keyboard remapping"
  iconName: "keyboard"
  property bool showDisconnected: false
  signal disconnectedToggled()
  readonly property color activeText: controller.darkMode ? controller.controlActiveIcon : controller.controlPrimaryText
  property var groups: Kmonad.groups([], [])
  readonly property bool attention: backend.entries.some(row => row.warning)
  readonly property var editor: DesktopEntries.applications.values.find(entry => entry.id === "keyboardeer")
  required property KmonadService backend
  Component.onCompleted: groups = Kmonad.groups(backend.entries, [])
  Connections {
    target: root.backend
    function onEntriesChanged() {
      root.groups = Kmonad.groups(root.backend.entries, root.groups.order)
    }
    function onReportChanged() { copied.stop() }
  }

  ListModel { id: devices }
  ListModel { id: offline }
  onGroupsChanged: {
    Kmonad.reconcile(devices, groups.main)
    Kmonad.reconcile(offline, groups.offline)
  }
  Component {
    id: keyboardRow
    KmonadKeyboardRow {
      controller: root.controller
      service: root.backend
      row: root.groups.byId[uid] || ({})
      unmatched: uid === root.groups.firstUnmatched
      firstOffline: uid === root.groups.offline[0]
      activeText: root.activeText
      onDetailsToggled: root.toggled()
    }
  }

  component Label: Text {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    font.family: root.controller.fontFamily
    font.pixelSize: 12
    color: root.controller.controlSecondaryText
  }
  GridLayout {
    id: setup
    visible: root.backend.missing !== ""
    Layout.fillWidth: true
    columns: width >= checkAgain.implicitWidth + 300 ? 3 : 2
    columnSpacing: Design.spacing.row
    rowSpacing: Design.spacing.related
    Rectangle {
      Layout.alignment: Qt.AlignTop
      implicitWidth: 36
      implicitHeight: 36
      radius: Design.radius.control
      color: root.controller.controlBackground
      LucideIcon {
        anchors.centerIn: parent
        source: root.controller.icon("unplug")
        color: root.controller.controlSecondaryText
      }
    }
    ColumnLayout {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      spacing: Design.spacing.tight
      Label {
        text: "Keyboard remapping isn’t installed"
        font.bold: true
        font.pixelSize: Design.settings.label
        color: root.controller.controlPrimaryText
      }
      Label { text: "Install " + root.backend.missing + " to manage keyboard mappings here." }
    }
    SettingsButton {
      id: checkAgain
      Layout.column: setup.columns === 3 ? 2 : 1
      Layout.row: setup.columns === 3 ? 0 : 1
      controller: root.controller
      text: "Check again"
      description: "Check whether " + root.backend.missing + " is installed"
      enabled: !root.backend.refreshing
      onClicked: root.backend.refresh()
    }
  }
  GridLayout {
    Layout.fillWidth: true
    visible: !root.backend.missing
    columns: width >= healthText.implicitWidth + counts.implicitWidth + columnSpacing ? 2 : 1
    Label {
      id: healthText
      text: root.backend.recovery === "start" ? "Keyboard remapping is stopped"
        : root.backend.healthy && root.attention ? "Attention required" : root.backend.health
      color: (root.backend.available && (!root.backend.healthy || root.attention)) || root.backend.recovery === "restart"
        ? root.controller.controlWarningText : root.activeText
      font.bold: true
    }
    Label {
      id: counts
      visible: root.backend.available
      Layout.fillWidth: parent.columns === 1
      text: Kmonad.summary(root.backend.entries)
    }
  }
  Label {
    visible: root.backend.recovery === "restart"
    text: "Restarting briefly interrupts remapping on all keyboards."
  }
  SettingsButton {
    controller: root.controller
    visible: root.backend.recovery !== ""
    enabled: !root.backend.busy
    text: root.backend.recovery === "start" ? "Start service" : "Restart service"
    onClicked: root.backend.recover()
  }
  Label { visible: text !== ""; text: root.backend.recoveryError; color: root.controller.controlWarningText }
  SettingsButton {
    controller: root.controller
    visible: !root.backend.available && !root.backend.missing && !root.backend.recovering
    text: "Retry now"
    enabled: !root.backend.refreshing && !root.backend.busy
    onClicked: root.backend.refresh()
  }
  Label {
    visible: !root.backend.available && root.backend.entries.length > 0
    text: "Last known keyboards · Status may be out of date"
  }
  Label { visible: root.backend.available && !root.backend.entries.length; text: "No keyboards or configurations found." }
  ColumnLayout {
    Layout.fillWidth: true
    visible: devices.count > 0
    spacing: Design.spacing.tight
    Repeater { model: devices; delegate: keyboardRow }
  }
  SettingsSection {
    id: disconnected
    Layout.fillWidth: true
    controller: root.controller
    framed: false
    visible: root.groups.count > 0
    title: root.groups.count === 1 ? "1 disconnected keyboard" : root.groups.count + " disconnected keyboards"
    iconName: "unplug"
    expanded: root.showDisconnected || root.groups.attention
    collapsible: !root.groups.attention
    onToggled: {
      root.toggled()
      root.disconnectedToggled()
    }
    ColumnLayout {
      Layout.fillWidth: true
      spacing: Design.spacing.tight
      Repeater { model: offline; delegate: keyboardRow }
    }
  }
  SettingsButton {
    controller: root.controller
    visible: !!root.editor && !root.backend.missing
    text: "Open KeyboarDeer"
    description: "Edit keyboard mappings in KeyboarDeer"
    onClicked: root.editor?.execute()
  }
  SettingsSection {
    id: diagnostics
    Layout.fillWidth: true
    controller: root.controller
    title: "Diagnostics"
    iconName: "info"
    framed: false
    collapsible: true
    expanded: false
    visible: !root.backend.missing
    summary: root.backend.diagnosing ? "Checking…" : root.backend.report?.summary || ""
    onToggled: {
      root.toggled()
      expanded = !expanded
    }
    Timer { id: copied; interval: 2200 }
    GridLayout {
      Layout.fillWidth: true
      columns: width >= runChecks.implicitWidth + copyReport.implicitWidth + columnSpacing ? 2 : 1
      SettingsButton {
        id: runChecks
        controller: root.controller
        text: root.backend.diagnosing ? "Checking…" : root.backend.report ? "Run again" : "Run diagnostics"
        enabled: !root.backend.busy
        onClicked: root.backend.diagnose()
      }
      SettingsButton {
        id: copyReport
        controller: root.controller
        visible: !!root.backend.report?.text && !root.backend.diagnosing
        text: copied.running ? "Copied" : "Copy diagnostics"
        description: "Copy all checks and suggested fixes to the clipboard"
        onClicked: {
          Quickshell.clipboardText = root.backend.report.text
          copied.restart()
        }
      }
    }
    Label { visible: text !== "" && !root.backend.diagnosing; text: diagnostics.summary }
    Repeater {
      model: root.backend.report?.issues || []
      delegate: ColumnLayout {
        id: issue
        required property var modelData
        Layout.fillWidth: true
        spacing: Design.spacing.tight
        Label {
          text: issue.modelData.summary
          color: issue.modelData.severity === "temporary" ? root.controller.controlPrimaryText : root.controller.controlWarningText
        }
        Label { text: issue.modelData.remediation || ""; visible: text !== "" }
        SettingsButton {
          id: details
          controller: root.controller
          visible: !!issue.modelData.technical
          checkable: true
          quiet: true
          text: checked ? "Hide details" : "Technical details"
          description: text + " · " + issue.modelData.summary
          onClicked: root.toggled()
        }
        Label { text: issue.modelData.technical || ""; visible: details.checked }
      }
    }
  }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import Quickshell.Io
import "SystemInformation.js" as Information
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  readonly property alias viewport: scroll.flickable
  required property var controller
  required property var openStorage
  property bool storage: false
  property bool storageVisited: false
  onStorageChanged: {
    if (storage) storageVisited = true
    scroll.resetPosition()
    if (active) refresh()
  }
  property bool active: false
  property var snapshot: null
  property string refreshed: ""
  onSnapshotChanged: refreshed = Qt.formatTime(new Date(), "HH:mm:ss")
  property string error: ""
  property bool loading: false
  spacing: 12

  onActiveChanged: {
    if (active) {
      scroll.resetPosition()
      refresh()
    }
  }
  function refresh() {
    if (loading) return
    error = ""
    loading = true
    if (!nativeInfo.enabled) fetch.running = true
  }

  function finishNative(data) {
    if (!page.loading) return
    if (typeof data?.hostname === "string" && Array.isArray(data.groups) && data.groups.length
        && data.groups.every(group => typeof group?.title === "string" && typeof group.icon === "string"
          && Array.isArray(group.rows) && group.rows.every(row => typeof row?.label === "string"
            && typeof row.value === "string" && Number.isFinite(row.usage)
            && (row.usage === -1 || (row.usage >= 0 && row.usage <= 1)))))
      page.snapshot = data
    else
      page.error = "Unable to read system information. Try refreshing."
    page.loading = false
  }

  BackendChannel {
    id: nativeInfo
    backend: page.controller.preferences?.backend ?? null
    module: "information"
    active: page.loading
    onReceived: data => page.finishNative(data)
    onInterrupted: page.finishNative(null)
  }

  function finishFetch(code, status, text) {
    if (!page.loading) return
    if (code !== 0 || status !== 0) {
      page.error = "Fastfetch could not load system information. Try refreshing."
    } else {
      try {
        page.snapshot = Information.normalize(JSON.parse(text))
      } catch (error) {
        page.error = "Unable to read system information. Try refreshing."
      }
    }
    page.loading = false
  }

  Process {
    id: fetch
    command: ["fastfetch", "--config", "none", "--structure",
      "Title:OS:Host:Kernel:Uptime:Packages:DE:WM:CPU:GPU:Memory:Swap:Disk", "--format", "json"]
    stdout: StdioCollector { id: output }
    onExited: (code, status) => page.finishFetch(code, status, output.text)
  }
  Timer {
    interval: 15000
    running: page.loading
    onTriggered: {
      page.loading = false
      fetch.running = false
      page.error = "System information request timed out. Try refreshing."
    }
  }

  component Label: Text {
    color: page.controller.controlPrimaryText
    font.family: page.controller.fontFamily
    font.pixelSize: 12
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }

  component InfoRow: ColumnLayout {
    id: infoRow
    required property var entry
    spacing: 8
    GridLayout {
      Layout.fillWidth: true
      columns: width >= 420 ? 2 : 1
      columnSpacing: 16
      rowSpacing: 4
      Label {
        Layout.preferredWidth: parent.columns === 2 ? 150 : -1
        Layout.fillWidth: parent.columns === 1
        Layout.alignment: Qt.AlignTop
        readonly property bool shared: !!infoRow.entry.mounts && infoRow.entry.mounts.length > 1
        text: shared ? (infoRow.entry.mounts.includes("/") ? "System" : infoRow.entry.mounts[0])
          + " · " + infoRow.entry.mounts.length + " mounts" : infoRow.entry.label
        activeFocusOnTab: shared
        Accessible.description: infoRow.entry.label
        HoverHandler { id: pathHover }
        SettingsHint {
          controller: page.controller
          text: infoRow.entry.label
          requested: parent.shared && (pathHover.hovered || parent.activeFocus)
        }
        color: page.controller.controlSecondaryText
      }
      TextEdit {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: (page.storage && infoRow.entry.free ? infoRow.entry.free + " free\n" : "") + infoRow.entry.value
        Accessible.name: infoRow.entry.label
        font.family: page.controller.fontFamily
        font.pixelSize: Design.settings.label
        color: page.controller.controlPrimaryText
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.Wrap
        readOnly: true
        selectByMouse: true
      }
    }
    Rectangle {
      Layout.fillWidth: true
      Layout.leftMargin: infoRow.width >= 420 ? 166 : 0
      implicitHeight: 6
      radius: 3
      visible: infoRow.entry.usage >= 0
      color: page.controller.controlSliderTrack
      Rectangle {
        width: parent.width * Math.max(0, infoRow.entry.usage)
        height: parent.height
        radius: 3
        color: page.controller.controlSecondaryText
      }
    }
  }

  RowLayout {
    Layout.fillWidth: true
    Label { Layout.fillWidth: true; text: page.storage ? "Storage" : "Overview"; font.pixelSize: Design.settings.title; font.bold: true }
    Label {
      visible: !page.loading && !page.error && !!page.refreshed
      text: "Updated " + page.refreshed
      font.pixelSize: Design.typography.caption
      color: page.controller.controlSecondaryText
    }
    SettingsButton {
      controller: page.controller
      visible: !page.storage && !!page.snapshot
      iconName: copied.running ? "circle-check" : "copy"
      description: copied.running ? "Copied" : "Copy system information"
      onClicked: {
        const info = page.snapshot
        const lines = [info.hostname, info.model, info.os].filter(Boolean)
        for (const group of info.groups) {
          lines.push("", group.title)
          for (const row of group.rows) lines.push(row.label + ": " + row.value)
        }
        Quickshell.clipboardText = lines.join("\n")
        copied.restart()
      }
      Timer { id: copied; interval: 1500 }
    }
    Controls.Button {
      id: refreshButton
      implicitWidth: 32
      implicitHeight: 32
      padding: 8
      enabled: !page.loading
      Accessible.name: "Refresh system information"
      onClicked: page.refresh()
      Controls.ToolTip.text: Accessible.name
      Controls.ToolTip.visible: hovered || activeFocus
      contentItem: LucideIcon {
        source: page.controller.icon("refresh-cw")
        color: page.controller.controlSecondaryText
      }
      background: Rectangle {
        radius: 10
        color: refreshButton.hovered ? page.controller.controlHover : page.controller.controlSurface
        border.color: refreshButton.activeFocus ? page.controller.controlActiveIcon : page.controller.controlSurfaceBorder
      }
    }
  }
  Label {
    Layout.fillWidth: true
    text: page.error ? page.error + (page.snapshot ? " Showing previous snapshot." : "")
      : page.loading ? "Loading system information…" : ""
    visible: text !== ""
    color: page.error ? page.controller.controlWarningText : page.controller.controlSecondaryText
    font.pixelSize: 11
  }
  SettingsScrollView {
    id: scroll
    Layout.fillWidth: true
    Layout.fillHeight: true
    ColumnLayout {
      width: scroll.availableWidth
      spacing: 16
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: summary.implicitHeight + 32
        visible: !page.storage && page.snapshot !== null
        radius: 18
        color: page.controller.controlSurface
        border.color: page.controller.controlSurfaceBorder
        RowLayout {
          id: summary
          anchors.fill: parent
          anchors.margins: 16
          spacing: 14
          LucideIcon {
            Layout.preferredWidth: 32
            Layout.preferredHeight: 32
            source: page.controller.icon("monitor")
            color: page.controller.controlActiveIcon
          }
          ColumnLayout {
            Layout.fillWidth: true
            spacing: 6
            Label { Layout.fillWidth: true; text: page.snapshot?.hostname || ""; font.pixelSize: 18; font.bold: true }
            Label { Layout.fillWidth: true; text: page.snapshot?.model || ""; visible: text !== "" }
            Label { Layout.fillWidth: true; text: page.snapshot?.os || ""; color: page.controller.controlSecondaryText }
          }
        }
      }
      Repeater {
        // The groups and rows are read-only. Keep their controls when only
        // values change; rebuild the affected list when its size changes.
        model: page.snapshot?.groups.length ?? 0
        delegate: SettingsSection {
          id: group
          required property int index
          readonly property var dataGroup: page.snapshot.groups[index]
          readonly property bool capacity: dataGroup.title === "Storage"
          visible: !page.storage || capacity
          Layout.fillWidth: true
          controller: page.controller
          title: page.storage && capacity ? "Filesystem usage" : dataGroup.title
          collapsible: !page.storage && dataGroup.title === "Hardware"
          summary: dataGroup.rows.find(row => row.usage >= 0)?.value || ""
          onToggled: { scroll.preservePosition(); expanded = !expanded }
          onCollapsibleChanged: if (!collapsible) expanded = true
          iconName: dataGroup.icon
          Repeater {
            model: group.dataGroup.rows.length
            delegate: ColumnLayout {
              id: detail
              required property int index
              Layout.fillWidth: true
              spacing: 12
              Rectangle { visible: detail.index > 0; Layout.fillWidth: true; implicitHeight: 1; color: page.controller.controlSurfaceBorder }
              InfoRow { Layout.fillWidth: true; entry: group.dataGroup.rows[detail.index] }
            }
          }
          SettingsButton {
            visible: !page.storage && group.capacity
            controller: page.controller
            text: "Manage drives…"
            onClicked: page.openStorage()
          }
        }
      }
      OptionalModule {
        module: "UsbStorageSettings.qml"
        active: page.storageVisited || page.storage
        visible: page.storage && status === Loader.Ready
        Layout.fillWidth: true
        initialProperties: () => ({
          controller: page.controller, preferences: page.controller.preferences,
          pageActive: Qt.binding(() => page.active && page.storage),
          viewport: scroll.flickable
        })
      }
    }
  }
}

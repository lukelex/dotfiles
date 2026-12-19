pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls.Basic as Controls
import Quickshell.Io
import "SystemInformation.js" as Information
import "DesignTokens.js" as Design

ColumnLayout {
  id: page
  required property var controller
  property bool active: false
  property var snapshot: null
  property string error: ""
  property bool loading: false
  spacing: 12

  onActiveChanged: {
    if (active) {
      scroll.contentItem.contentY = 0
      refresh()
    }
  }
  function refresh() {
    if (loading) return
    error = ""
    loading = true
    fetch.running = true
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
    RowLayout {
      Layout.fillWidth: true
      spacing: 10
      LucideIcon {
        Layout.preferredWidth: 18
        Layout.preferredHeight: 18
        Layout.alignment: Qt.AlignTop
        source: page.controller.icon(infoRow.entry.icon)
        color: page.controller.controlSecondaryText
      }
      ColumnLayout {
        Layout.fillWidth: true
        spacing: 4
        Label {
          Layout.fillWidth: true
          text: infoRow.entry.label
          color: page.controller.controlSecondaryText
          font.pixelSize: 11
        }
        Label { Layout.fillWidth: true; text: infoRow.entry.value }
      }
    }
    Rectangle {
      Layout.fillWidth: true
      Layout.leftMargin: 28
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
    Label { Layout.fillWidth: true; text: "Overview"; font.pixelSize: Design.settings.title; font.bold: true }
    Controls.Button {
      id: refreshButton
      implicitWidth: 32
      implicitHeight: 32
      padding: 8
      enabled: !page.loading
      Accessible.name: "Refresh system information"
      onClicked: page.refresh()
      Controls.ToolTip.text: Accessible.name
      Controls.ToolTip.visible: hovered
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
  Controls.ScrollView {
    id: scroll
    Layout.fillWidth: true
    Layout.fillHeight: true
    contentWidth: availableWidth
    clip: true
    Binding {
      target: scroll.contentItem
      property: "boundsBehavior"
      value: Flickable.StopAtBounds
    }
    ColumnLayout {
      width: scroll.availableWidth
      spacing: 16
      Rectangle {
        Layout.fillWidth: true
        implicitHeight: summary.implicitHeight + 32
        visible: page.snapshot !== null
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
        delegate: Rectangle {
          id: group
          required property int index
          readonly property var dataGroup: page.snapshot.groups[index]
          Layout.fillWidth: true
          implicitHeight: groupContent.implicitHeight + 28
          radius: 18
          color: page.controller.controlSurface
          border.color: page.controller.controlSurfaceBorder
          ColumnLayout {
            id: groupContent
            anchors.fill: parent
            anchors.margins: 14
            spacing: 14
            RowLayout {
              spacing: 10
              LucideIcon {
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20
                source: page.controller.icon(group.dataGroup.icon)
                color: page.controller.controlActiveIcon
              }
              Label { text: group.dataGroup.title; font.pixelSize: 14; font.bold: true }
            }
            Repeater {
              model: group.dataGroup.rows.length
              delegate: ColumnLayout {
                id: detail
                required property int index
                Layout.fillWidth: true
                spacing: 12
                Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: page.controller.controlSurfaceBorder }
                InfoRow { Layout.fillWidth: true; entry: group.dataGroup.rows[detail.index] }
              }
            }
          }
        }
      }
    }
  }
}

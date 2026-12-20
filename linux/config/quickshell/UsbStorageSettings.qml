pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

ColumnLayout {
  id: page
  required property var controller
  required property var preferences
  required property bool pageActive
  required property Flickable viewport
  readonly property UsbStorageService service: UsbStorageService {
    backend: page.preferences.backend
    visible: page.pageActive
    onChanging: state => page.rememberPosition(state)
  }
  spacing: 16

  function rememberPosition(state) {
    if (!pageActive || !viewport || viewport.moving) return
    const paths = new Set(state.fstabMounts.map(mount => mount.target))
    for (const disk of state.devices)
      for (const volume of disk.volumes) paths.add(volume.path)
    const groups = []
    for (let i = 0; i < drives.count; ++i) {
      const drive = drives.itemAt(i) as DriveRow
      if (drive) groups.push(drive.rows)
    }
    groups.push(mounts)
    for (const group of groups) {
      for (let i = 0; i < group.count; ++i) {
        const row = group.itemAt(i)
        if (!row || !paths.has(row.entry.path || row.entry.target)) continue
        const y = row.mapToItem(viewport, 0, 0).y
        if (y + row.height <= 0 || y >= viewport.height) continue
        restore.row = row
        restore.offset = y
        restore.startY = viewport.contentY
        restore.restart()
        return
      }
    }
  }
  Timer {
    id: restore
    property Item row
    property real offset
    property real startY
    interval: 16
    onTriggered: {
      const view = page.viewport
      if (!row || !page.pageActive || view.moving || view.contentY !== startY) return
      const delta = row.mapToItem(view, 0, 0).y - offset
      view.contentY = Math.max(view.originY, Math.min(view.originY + view.contentHeight - view.height, startY + delta))
    }
  }

  component Label: Text {
    color: page.controller.controlPrimaryText
    font.family: page.controller.fontFamily
    font.pixelSize: 12
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
  }
  component Button: SettingsButton { controller: page.controller }
  component OpenFolder: Button {
    required property string path
    visible: path.startsWith("/")
    enabled: !page.service.busy
    text: "Open"
    description: "Open " + path + " in the file manager"
    onClicked: Qt.openUrlExternally("file://" + path.split("/").map(part => encodeURIComponent(part)).join("/"))
  }

  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "USB drives"
    iconName: "hard-drive"
    Label {
      Layout.fillWidth: true
      visible: page.service.devices.length === 0 && !page.service.readError
      text: page.service.ready ? "No USB storage devices connected." : "Checking for USB drives…"
      color: page.controller.controlSecondaryText
    }
    Label {
      Layout.fillWidth: true
      visible: page.service.readError !== ""
      text: page.service.readError
      color: page.controller.controlWarningText
    }
    StorageRows {
      id: drives
      key: "id"
      entries: page.service.devices
      delegate: DriveRow {}
    }
  }
  component DriveRow: ColumnLayout {
        id: driveRow
        required property var entry
        readonly property alias rows: volumes
        required property int index
        Layout.fillWidth: true
        spacing: 8
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; visible: driveRow.index > 0; color: page.controller.controlSurfaceBorder }
        Label { Layout.fillWidth: true; text: driveRow.entry.name; font.bold: true }
        Label {
          Layout.fillWidth: true
          text: page.formatSize(driveRow.entry.size) + " · " + (driveRow.entry.volumes.length ? driveRow.entry.volumes.length + (driveRow.entry.volumes.length === 1 ? " volume" : " volumes") : "No mountable volumes")
          color: page.controller.controlSecondaryText
        }
        StorageRows {
          id: volumes
          key: "path"
          entries: driveRow.entry.volumes
          delegate: GridLayout {
            id: volumeRow
            required property var entry
            Layout.fillWidth: true
            columns: width < 410 ? 2 : 3
            columnSpacing: 8
            rowSpacing: 8
            ColumnLayout {
              Layout.columnSpan: volumeRow.columns === 2 ? 2 : 1
              Layout.fillWidth: true
              Layout.minimumWidth: 0
              Label { Layout.fillWidth: true; text: volumeRow.entry.name }
              Label {
                Layout.fillWidth: true
                text: volumeRow.entry.mounts.length ? volumeRow.entry.mounts.join(", ") : volumeRow.entry.filesystem + " · Not mounted"
                color: page.controller.controlSecondaryText
              }
            }
            OpenFolder { path: volumeRow.entry.mounts[0] || "" }
            Button {
              text: volumeRow.entry.mounts.length ? "Unmount safely" : "Mount"
              enabled: page.service.ready && !page.service.busy
              description: text + " " + volumeRow.entry.name
              onClicked: page.service.run(volumeRow.entry.mounts.length ? "unmount" : "mount",
                volumeRow.entry.path, volumeRow.entry.diskSequence ?? "")
            }
          }
        }
  }

  SettingsSection {
    Layout.fillWidth: true
    visible: page.service.fstabMounts.length > 0
    controller: page.controller
    title: "Other mounted volumes"
    iconName: "network"
    Label {
      Layout.fillWidth: true
      text: "Currently mounted filesystems configured in fstab. System mounts are omitted."
      color: page.controller.controlSecondaryText
    }
    StorageRows {
      id: mounts
      key: "target"
      entries: page.service.fstabMounts
      delegate: ColumnLayout {
        id: fstabRow
        required property var entry
        required property int index
        Layout.fillWidth: true
        spacing: 8
        Rectangle { Layout.fillWidth: true; implicitHeight: 1; visible: fstabRow.index > 0; color: page.controller.controlSurfaceBorder }
        GridLayout {
          id: mountGrid
          Layout.fillWidth: true
          columns: width < 410 ? 2 : 3
          columnSpacing: 8
          rowSpacing: 8
          ColumnLayout {
            Layout.columnSpan: mountGrid.columns === 2 ? 2 : 1
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Label { Layout.fillWidth: true; text: fstabRow.entry.target; font.bold: true }
            Label {
              Layout.fillWidth: true
              text: fstabRow.entry.source + " · " + fstabRow.entry.filesystem
              color: page.controller.controlSecondaryText
            }
          }
          OpenFolder { path: fstabRow.entry.target }
          Button {
            text: "Unmount safely"
            enabled: page.service.ready && !page.service.busy
            description: "Unmount " + fstabRow.entry.target + " safely"
            onClicked: page.service.run("unmount-fstab", fstabRow.entry.target, fstabRow.entry.mountId ?? "")
          }
        }
      }
    }
  }
  Label {
    Layout.fillWidth: true
    visible: page.service.actionError !== ""
    text: page.service.actionError
    color: page.controller.controlWarningText
  }
  Label {
    Layout.fillWidth: true
    visible: page.service.result !== ""
    text: page.service.result
    color: page.controller.controlSecondaryText
  }

  SettingsSection {
    Layout.fillWidth: true
    controller: page.controller
    title: "USB preferences"
    iconName: "usb"
    SettingsToggle {
      Layout.fillWidth: true
      controller: page.controller
      text: "Automatically mount USB drives"
      checked: page.service.automount
      enabled: page.service.ready && !page.service.busy && page.preferences.ready && !page.preferences.busy
      onClicked: page.service.run("automount")
    }
    Label {
      Layout.fillWidth: true
      visible: page.service.ready
      text: page.service.automount ? "Turning this off leaves mounted drives connected." : "Turning this on also mounts connected USB drives."
      color: page.controller.controlSecondaryText
    }
  }

  function formatSize(bytes) {
    if (!Number.isFinite(bytes) || bytes <= 0) return "Size unavailable"
    const units = ["B", "KiB", "MiB", "GiB", "TiB"]
    let unit = 0
    while (bytes >= 1024 && unit < units.length - 1) { bytes /= 1024; unit++ }
    return bytes.toFixed(unit === 0 ? 0 : 1) + " " + units[unit]
  }
}

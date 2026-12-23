pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import "DesignTokens.js" as Design

ColumnLayout {
  id: sources
  required property var controller
  required property var collectionService
  readonly property var library: collectionService
  signal addFolder()
  readonly property var names: Object.keys(library.albums).sort()
  property string confirming: ""
  spacing: Design.spacing.small
  enabled: !library.busy
  component Detail: Text {
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    textFormat: Text.PlainText
    wrapMode: Text.Wrap
    font.family: sources.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: sources.controller.controlSecondaryText
  }
  Detail {
    text: "Additional folders appear in All and shuffle. Only the primary folder is copied offline."
  }
  Repeater {
    model: sources.library.state.folders ?? []
    delegate: RowLayout {
      id: folder
      required property string modelData
      Layout.fillWidth: true
      Detail { text: decodeURIComponent(folder.modelData.slice(7)) }
      SettingsButton {
        controller: sources.controller
        text: "Remove"
        description: "Remove folder from gallery without deleting its images"
        onClicked: sources.library.run("removeFolder", folder.modelData)
      }
    }
  }
  SettingsButton {
    controller: sources.controller
    text: "Add folder…"
    onClicked: sources.addFolder()
  }
  Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: sources.controller.controlSurfaceBorder }
  Detail { text: "Use the image actions menu to add or remove images. Deleting a collection keeps the files." }
  RowLayout {
    Layout.fillWidth: true
    SettingsTextField {
      id: nameInput
      controller: sources.controller
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      maximumLength: 50
      placeholderText: "Collection name"
      Accessible.name: placeholderText
      onAccepted: if (create.enabled) create.clicked()
      Connections {
        target: sources
        function onNamesChanged() {
          if (sources.names.includes(nameInput.text.trim())) nameInput.clear()
        }
      }
    }
    SettingsButton {
      id: create
      controller: sources.controller
      text: "Create"
      enabled: !!nameInput.text.trim() && !sources.names.includes(nameInput.text.trim())
      onClicked: sources.library.run("createAlbum", JSON.stringify([nameInput.text.trim(), ""]))
    }
  }
  Repeater {
    model: sources.names
    delegate: RowLayout {
      id: entry
      Layout.fillWidth: true
      required property string modelData
      readonly property bool deleting: sources.confirming === modelData
      Detail { text: entry.modelData + " · " + (sources.library.albums[entry.modelData]?.length ?? 0) }
      SettingsButton {
        visible: entry.deleting
        controller: sources.controller
        text: "Cancel"
        onClicked: sources.confirming = ""
      }
      SettingsButton {
        controller: sources.controller
        destructive: entry.deleting
        text: entry.deleting ? "Delete" : "Remove…"
        onClicked: {
          if (entry.deleting) sources.library.run("removeAlbum", JSON.stringify([entry.modelData, ""]))
          sources.confirming = entry.deleting ? "" : entry.modelData
        }
      }
    }
  }
  Detail {
    visible: !!sources.library.error
    text: sources.library.error
    color: sources.controller.controlWarningText
  }
}

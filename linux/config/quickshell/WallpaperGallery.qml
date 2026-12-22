pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import Qt.labs.folderlistmodel
import "DesignTokens.js" as Design

ListView {
  id: gallery
  required property var controller
  required property url folderUrl
  required property string selected
  property var cachedImages: null
  property var favorites: []
  required property var recent
  signal preview(string url)
  orientation: ListView.Horizontal
  boundsBehavior: Flickable.StopAtBounds
  clip: true
  spacing: Design.spacing.small
  implicitHeight: count || favorites.length || recent.length ? 104 : 36
  Controls.ScrollBar.horizontal: Controls.ScrollBar {}
  FolderListModel {
    id: folder
    folder: gallery.folderUrl
    showDirs: false
    showOnlyReadable: true
    caseSensitive: false
    nameFilters: ["*.png", "*.jpg", "*.jpeg", "*.webp", "*.bmp", "*.gif"]
    sortField: FolderListModel.Name
  }
  model: cachedImages ?? folder
  Text {
    anchors.centerIn: parent
    width: parent.width
    horizontalAlignment: Text.AlignHCenter
    wrapMode: Text.Wrap
    visible: !gallery.count && !gallery.favorites.length && !gallery.recent.length
    text: folder.status === FolderListModel.Loading ? "Loading images…" : "No readable images in this folder."
    font.family: gallery.controller.fontFamily
    font.pixelSize: Design.typography.body
    color: gallery.controller.controlSecondaryText
  }
  component Thumbnail: Controls.Button {
    id: thumb
    required property string path
    property string pressedUrl
    width: 130
    height: 88
    padding: 4
    Accessible.name: decodeURIComponent(path.split("/").pop())
    Accessible.selected: path === gallery.selected
    onPressed: pressedUrl = path
    onClicked: if (pressedUrl === path) gallery.preview(path)
    onActiveFocusChanged: if (activeFocus) {
      const left = mapToItem(gallery.contentItem, 0, 0).x
      if (left < gallery.contentX) gallery.contentX = left
      else if (left + width > gallery.contentX + gallery.width)
        gallery.contentX = left + width - gallery.width
    }
    contentItem: Item {
      Image {
        id: previewImage
        anchors.fill: parent
        source: thumb.path
        asynchronous: true
        sourceSize: Qt.size(256, 160)
        fillMode: Image.PreserveAspectCrop
        clip: true
      }
      Text {
        anchors.centerIn: parent
        width: parent.width
        visible: previewImage.status === Image.Error
        text: "Preview unavailable"
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.Wrap
        font.family: gallery.controller.fontFamily
        font.pixelSize: Design.typography.caption
        color: gallery.controller.controlSecondaryText
      }
      Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 4
        visible: thumb.Accessible.selected
        width: 24
        height: 24
        radius: 12
        color: gallery.controller.controlSurface
        LucideIcon {
          anchors.centerIn: parent
          width: 16
          height: 16
          source: gallery.controller.icon("circle-check")
          color: gallery.controller.controlPrimaryText
        }
      }
    }
    background: Rectangle {
      radius: Design.radius.control
      color: thumb.hovered ? gallery.controller.controlHover : "transparent"
      border.width: thumb.activeFocus || thumb.Accessible.selected ? 2 : 0
      border.color: gallery.controller.controlActiveIcon
    }
    SettingsHint {
      controller: gallery.controller
      requested: thumb.hovered || thumb.activeFocus
      text: thumb.Accessible.name
    }
  }
  header: Row {
    Text {
      visible: gallery.favorites.length > 0
      anchors.verticalCenter: parent.verticalCenter
      text: "Favorites"
      font.family: gallery.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: gallery.controller.controlSecondaryText
    }
    Repeater {
      model: gallery.favorites
      delegate: Thumbnail {
        required property string modelData
        path: modelData
      }
    }
    spacing: Design.spacing.small
    Text {
      visible: gallery.recent.length > 0
      anchors.verticalCenter: parent.verticalCenter
      text: "Recent"
      font.family: gallery.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: gallery.controller.controlSecondaryText
    }
    Repeater {
      model: gallery.recent
      delegate: Thumbnail {
        required property string modelData
        path: modelData
      }
    }
    Text {
      visible: gallery.recent.length > 0
      anchors.verticalCenter: parent.verticalCenter
      text: "Folder"
      font.family: gallery.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: gallery.controller.controlSecondaryText
    }
  }
  delegate: Thumbnail {
    required property int index
    path: gallery.cachedImages ? gallery.cachedImages[index] : folder.get(index, "fileUrl").toString()
  }
}

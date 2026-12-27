pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Layouts
import QtQuick.Dialogs
import QtCore

ColumnLayout {
  id: editor
  required property var controller
  required property var user
  required property string error
  required property bool busy
  signal cancel()
  signal save(var args)
  property string picture: "keep"
  property var capture: null
  property bool cameraOpen: false
  property bool rendering: false
  property string problem: ""
  spacing: 10
  enabled: !rendering
  Component.onCompleted: {
    display.text = user.fullName || ""
    display.forceActiveFocus()
  }
  onVisibleChanged: if (!visible) cameraOpen = false
  function select(source, frame = null) {
    cameraOpen = false
    capture = frame
    picture = source
    zoom.value = 1
    photo.x = Qt.binding(() => (crop.width - photo.width) / 2)
    photo.y = Qt.binding(() => (crop.height - photo.height) / 2)
    problem = ""
  }
  function submit() {
    const args = { name: user.name, uid: user.uid, display: display.text.trim(), picture }
    if (picture === "keep" || picture === "clear") return save(args)
    if (!crop.visible || photo.status !== Image.Ready) return
    rendering = true
    const started = crop.grabToImage(result => {
      rendering = false
      const dir = decodeURIComponent(StandardPaths.writableLocation(StandardPaths.RuntimeLocation).toString().replace(/^file:\/\//, ""))
      args.picture = "qs-avatar-" + Date.now() + "-" + Math.random().toString(36).slice(2) + ".png"
      if (!dir || !result.saveToFile(dir + "/" + args.picture)) {
        problem = "Could not prepare the picture."
        return
      }
      save(args)
    }, Qt.size(512, 512))
    if (!started) {
      rendering = false
      problem = "Could not render the picture."
    }
  }
  PageText { controller: editor.controller; text: "Display name" }
  SettingsTextField {
    id: display
    controller: editor.controller
    Layout.fillWidth: true
    Accessible.name: "Display name"
    placeholderText: editor.user.name
    maximumLength: 128
  }
  PageText {
    controller: editor.controller
    text: "Your profile picture is visible on the login screen."
    color: controller.controlSecondaryText
  }
  FileDialog {
    id: picker
    nameFilters: ["Images (*.jpg *.jpeg *.png *.webp *.JPG *.JPEG *.PNG *.WEBP)"]
    onAccepted: editor.select(selectedFile.toString())
  }
  Loader {
    Layout.fillWidth: true
    active: editor.cameraOpen && editor.visible && editor.Window.window?.visible === true
    visible: active
    sourceComponent: ProfileCamera {
      controller: editor.controller
      onCaptured: frame => editor.select(frame.url.toString(), frame)
      onCancel: editor.cameraOpen = false
    }
  }
  AccountAvatar {
    visible: !editor.cameraOpen && !crop.visible
    implicitWidth: 96
    controller: editor.controller
    user: editor.user
    label: display.text.trim() || editor.user.name
    picture: editor.picture === "keep" ? editor.user.avatar || "" : ""
  }
  AvatarCircle {
    visible: !editor.cameraOpen && editor.picture !== "keep" && editor.picture !== "clear"
    implicitWidth: 160
    implicitHeight: 160
    color: editor.controller.controlBackground
    Item {
      id: crop
      anchors.fill: parent
      clip: true
      Image {
        id: photo
        source: editor.picture === "keep" || editor.picture === "clear" ? "" : editor.picture
        autoTransform: true
        sourceSize: Qt.size(2048, 2048)
        readonly property real ratio: crop.width * zoom.value / Math.max(1, Math.min(implicitWidth, implicitHeight))
        width: implicitWidth * ratio
        height: implicitHeight * ratio
      }
      MouseArea {
        anchors.fill: parent
        drag.target: photo
        drag.minimumX: crop.width - photo.width
        drag.maximumX: 0
        drag.minimumY: crop.height - photo.height
        drag.maximumY: 0
      }
    }
  }
  LevelSlider {
    id: zoom
    controller: editor.controller
    Layout.preferredWidth: 160
    visible: crop.visible
    Accessible.name: "Picture zoom"
    from: 1
    to: 4
    onMoved: {
      photo.x = Math.max(crop.width - photo.width, Math.min(0, photo.x))
      photo.y = Math.max(crop.height - photo.height, Math.min(0, photo.y))
    }
  }
  Flow {
    visible: !editor.cameraOpen
    Layout.fillWidth: true
    spacing: 6
    SettingsButton { controller: editor.controller; text: "Choose file…"; onClicked: picker.open() }
    SettingsButton { controller: editor.controller; text: editor.capture ? "Retake" : "Camera"; onClicked: editor.cameraOpen = true }
    SettingsButton { controller: editor.controller; text: "Clear"; onClicked: editor.select("clear") }
  }
  Flow {
    Layout.fillWidth: true
    visible: !editor.cameraOpen
    spacing: 8
    Repeater {
      model: ["Orbit", "Peaks", "Tide", "Tiles"]
      Controls.Button {
        id: preset
        required property string modelData
        Accessible.name: "Use " + modelData
        padding: 4
        onClicked: editor.select(thumbnail.picture.toString())
        background: Rectangle {
          radius: width / 2
          color: preset.visualFocus || preset.hovered ? editor.controller.controlActiveIcon : "transparent"
        }
        contentItem: AccountAvatar {
          id: thumbnail
          controller: editor.controller
          user: null
          picture: Qt.resolvedUrl("avatars/" + preset.modelData + ".svg")
        }
      }
    }
  }
  PageText {
    controller: editor.controller
    visible: !!text
    color: controller.controlWarningText
    text: editor.problem || (photo.status === Image.Error ? "Could not load the picture." : editor.error)
  }
  RowLayout {
    visible: !editor.cameraOpen
    SettingsButton {
      controller: editor.controller
      text: editor.busy ? "Saving…" : "Save"
      primary: true
      enabled: !crop.visible || photo.status === Image.Ready
      onClicked: editor.submit()
    }
    SettingsButton { controller: editor.controller; text: "Cancel"; onClicked: editor.cancel() }
  }
}

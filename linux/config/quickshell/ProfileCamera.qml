pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as Controls
import QtQuick.Layouts
import QtMultimedia

ColumnLayout {
  id: view
  required property var controller
  signal captured(var frame)
  signal cancel()
  property bool pending: false
  property string problem: ""
  MediaDevices { id: devices }
  Controls.ComboBox {
    id: choice
    Layout.fillWidth: true
    Accessible.name: "Camera"
    model: devices.videoInputs.map(device => device.description)
    visible: count > 1
  }
  CaptureSession {
    camera: Camera {
      id: camera
      cameraDevice: devices.videoInputs[choice.currentIndex] ?? devices.defaultVideoInput
      active: choice.currentIndex >= 0
    }
    videoOutput: preview
  }
  VideoOutput {
    id: preview
    visible: camera.active
    Layout.fillWidth: true
    Layout.preferredHeight: 200
    fillMode: VideoOutput.PreserveAspectCrop
  }
  PageText {
    controller: view.controller
    text: !choice.count ? "No camera detected." : camera.errorString || view.problem
    visible: !!text
  }
  RowLayout {
    SettingsButton {
      controller: view.controller
      text: "Take photo"
      enabled: camera.active && preview.sourceRect.width > 0 && !view.pending
      onClicked: {
        view.pending = true
        if (!preview.grabToImage(frame => {
          camera.stop()
          view.captured(frame)
        }, Qt.size(Math.round(720 * preview.width / preview.height), 720))) {
          view.pending = false
          view.problem = "Could not capture a frame."
        }
      }
    }
    SettingsButton { controller: view.controller; text: "Cancel"; onClicked: view.cancel() }
  }
}

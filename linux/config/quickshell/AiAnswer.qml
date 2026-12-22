pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls.Basic as Controls
import "DesignTokens.js" as Design

Item {
  id: view
  required property var controller
  required property var job
  signal closeRequested()
  function scroll(step) {
    pane.contentY = Math.max(0, Math.min(pane.contentHeight - pane.height, pane.contentY + step))
  }
  Flickable {
    id: pane
    width: parent.width
    height: Math.max(0, buttons.y - 8)
    contentHeight: content.height
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    Controls.ScrollBar.vertical: Controls.ScrollBar {}
    Column {
      id: content
      width: pane.width - 12
      spacing: 8
      TextEdit {
        width: parent.width
        readOnly: true
        selectByMouse: true
        activeFocusOnPress: false
        textFormat: TextEdit.PlainText
        wrapMode: TextEdit.Wrap
        text: view.job?.text || (view.job?.busy ? "Working…" : "")
        font.family: view.controller.fontFamily
        font.pixelSize: Design.typography.section
        color: view.controller.controlPrimaryText
      }
      Text {
        width: parent.width
        text: view.job?.error ?? ""
        visible: !!text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: view.controller.controlWarningText
        font.family: view.controller.fontFamily
        font.pixelSize: Design.typography.body
      }
      Repeater {
        model: view.job?.sources ?? []
        delegate: Text {
          required property string modelData
          required property int index
          width: content.width
          text: "[" + (index + 1) + "] " + modelData
          textFormat: Text.PlainText
          wrapMode: Text.WrapAnywhere
          color: view.controller.controlActiveIcon
          font.family: view.controller.fontFamily
          font.pixelSize: Design.typography.body
          font.underline: true
          TapHandler { onTapped: Qt.openUrlExternally(parent.modelData) }
        }
      }
    }
  }
  Row {
    id: buttons
    anchors.bottom: parent.bottom
    anchors.right: parent.right
    spacing: 8
    NotificationButton {
      controller: view.controller
      text: "Copy"
      enabled: !!view.job?.text
      keyboardEnabled: false
      onClicked: view.job.copy()
    }
    NotificationButton {
      controller: view.controller
      text: view.job?.busy ? "Stop" : "Done"
      keyboardEnabled: false
      onClicked: {
        view.job.stop()
        view.closeRequested()
      }
    }
  }
}

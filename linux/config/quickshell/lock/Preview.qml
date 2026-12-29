import QtQuick
import QtQuick.Window

Window {
  id: preview
  visible: true
  width: 960
  height: 540
  color: "black"
  title: "Lock preview — Enter unlocks · Esc hides prompt or closes"
  LockScreen {
    id: scene
    anchors.fill: parent
    focus: true
    property int characters: 0
    onExitFinished: preview.close()
    Component.onCompleted: {
      const args = Qt.application.arguments
      wallpaper = { sharp: args[args.length - 2], blur: args[args.length - 1] }
    }
    Keys.onPressed: event => {
      event.accepted = true
      if (event.key === Qt.Key_Escape) {
        if (!editing)
          preview.close()
        characters = 0
        dismissPrompt()
      }
      else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
        unlocking = true
      else if (event.key === Qt.Key_F2) {
        characters = 0
        showCount(0)
        message = qsTr("Try again")
      }
      else {
        if (event.key === Qt.Key_Backspace)
          characters = Math.max(0, characters - 1)
        else if (event.key === Qt.Key_U && (event.modifiers & Qt.ControlModifier))
          characters = 0
        else if (event.text.length)
          characters++
        message = qsTr("Password")
        showCount(characters)
      }
    }
  }
}

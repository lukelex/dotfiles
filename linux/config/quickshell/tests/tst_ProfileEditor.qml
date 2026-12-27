import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  id: fixture
  name: "ProfileEditor"
  visible: true
  when: windowShown
  width: 360
  height: 600
  ProfileEditor {
    id: editor
    width: fixture.width
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: Design.typography.family,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
    user: ({ name: "test", uid: 1001, fullName: "Test Person" })
    busy: false
    error: ""
  }
  SignalSpy { id: saves; target: editor; signalName: "save" }
  function test_draft() {
    editor.submit()
    compare(saves.signalArguments[0][0].picture, "keep")
    editor.select(Qt.resolvedUrl("../avatars/Orbit.svg").toString())
    compare(saves.count, 1)
    editor.select("clear")
    editor.submit()
    compare(saves.signalArguments[1][0], { name: "test", uid: 1001, display: "Test Person", picture: "clear" })
  }
}

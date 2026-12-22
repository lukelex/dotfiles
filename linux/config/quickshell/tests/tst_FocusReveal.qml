import QtQuick
import QtQuick.Controls.Basic
import QtTest
import ".."

TestCase {
  id: test
  name: "FocusReveal"
  visible: true
  when: windowShown
  width: 320
  height: 260
  Flickable {
    id: viewport
    width: 300
    height: 120
    contentHeight: 400
    clip: true
    FocusReveal { id: reveal; view: viewport }
    Button { id: first; y: 0; height: 36 }
    Button { id: middle; y: 160; height: 36 }
    Button { id: last; y: 364; height: 36 }
  }
  Button { id: outside; y: 180 }
  function test_keyboard() {
    first.forceActiveFocus(Qt.TabFocusReason)
    compare(viewport.contentY, 0)
    keyClick(Qt.Key_Tab)
    tryVerify(() => middle.activeFocus)
    compare(viewport.contentY, 80)
    last.forceActiveFocus(Qt.TabFocusReason)
    compare(viewport.contentY, 280)
    outside.forceActiveFocus(Qt.TabFocusReason)
    compare(viewport.contentY, 280)
    reveal.enabled = false
    first.forceActiveFocus(Qt.TabFocusReason)
    compare(viewport.contentY, 280)
    reveal.enabled = true
    outside.forceActiveFocus()
    first.forceActiveFocus(Qt.BacktabFocusReason)
    compare(viewport.contentY, 0)
  }
}

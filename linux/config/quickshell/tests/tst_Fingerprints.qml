import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  name: "Fingerprints"
  visible: true
  when: windowShown
  width: 480
  height: 560
  FingerprintSettings {
    id: card
    visible: false
    width: 320
    controller: Object.assign({}, Design.palette(true), {
      fontFamily: Design.typography.family,
      icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
  }
  function test_choicesAndCancellation() {
    card.snapshot = {fingers: ["right-thumb"]}
    compare(card.available.length, 9)
    verify(!card.available.includes("right-thumb"))
    compare(card.label(card.available[0]), "Right index finger")
    card.confirmation = "right-thumb"
    card.cancel()
    compare(card.confirmation, "")
    compare(card.fingers, ["right-thumb"])
    card.snapshot = {fingers: []}
    compare(card.available.length, 10)
  }
  function test_scan() {
    card.visible = true
    compare(card.action, "read")
    card.receive('{"reader":"/device","fingers":[]}')
    card.finish(0, "")
    card.run("enroll", "left-thumb")
    card.run("verify", "right-thumb")
    compare(card.target, "left-thumb")
    card.receive('{"progress":"Lift finger","stages":1}')
    compare(card.accepted, 1)
    compare(card.progress, 0)
    verify(card.message.includes("Lift finger"))
    card.cancel()
    card.receive('{"reader":"/device","fingers":["left-thumb"]}')
    compare(card.fingers.length, 0)
    card.finish(143, "")
    compare(card.action, "read")
    card.finish(1, "Reader busy")
    compare(card.message, "Reader busy")
    verify(!card.busy)
    card.visible = false
  }
  function test_progress() {
    card.visible = true
    card.receive('{"reader":"/device","fingers":[]}')
    card.finish(0, "")
    card.run("enroll", "right-thumb")
    const view = findChild(card, "enrollmentProgress")
    verify(view.visible)
    card.receive('{"progress":"Scan now","total":4}')
    compare(card.progress, 0)
    card.receive('{"progress":"Lift finger","stages":2}')
    tryCompare(view, "fill", 0.5)
    verify(waitForRendering(view))
    card.receive('{"progress":"Try again","stages":2}')
    compare(card.progress, 0.5)
    card.receive('{"progress":"Lift finger","stages":4}')
    verify(card.progress < 1)
    card.receive('{"reader":"/device","fingers":["right-thumb"]}')
    card.finish(0, "")
    tryCompare(view, "fill", 1)
    verify(card.completed)
    card.cancel()
    verify(!view.visible)
    card.visible = false
  }
  function test_rowActions() {
    card.visible = true
    const snapshot = '{"reader":"/device","fingers":["right-thumb","left-thumb"]}'
    card.receive(snapshot)
    card.finish(0, "")
    const choice = findChild(card, "enrollmentChoice")
    choice.activated(2)
    const selected = card.selected
    const verifyLeft = findChild(card, "verify:left-thumb")
    verifyLeft.click()
    compare(verifyLeft.text, "Cancel")
    verify(!findChild(card, "verify:right-thumb").enabled)
    card.receive('{"progress":"Scan now"}')
    verify(findChild(card, "feedback:left-thumb").visible)
    verify(!findChild(card, "feedback:right-thumb").visible)
    card.receive(snapshot)
    card.finish(0, "")
    compare(card.available[choice.currentIndex], selected)
    findChild(card, "remove:right-thumb").click()
    compare(card.confirmation, "right-thumb")
    verify(findChild(card, "feedback:right-thumb").visible)
    verify(!findChild(card, "feedback:left-thumb").visible)
    card.cancel()
    compare(card.fingers.length, 2)
    card.visible = false
  }
}

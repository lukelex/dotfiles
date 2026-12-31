import QtQuick
import QtTest
import ".."
import "../DesignTokens.js" as Design

TestCase {
  name: "Fingerprints"
  visible: true
  when: windowShown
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
}

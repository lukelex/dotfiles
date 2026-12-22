import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../DesignTokens.js" as Design
import "../ApplicationSearch.js" as Search

TestCase {
  id: test
  name: "ApplicationPicker"
  visible: true
  when: windowShown
  width: 520
  height: 354
  property bool dark: true

  ApplicationPickerView {
    id: picker
    controller: Object.assign({}, Design.palette(test.dark), {
      fontFamily: "Sans", icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
    iconPath: () => ""
    reducedMotion: true
  }
  SignalSpy { id: launched; target: picker; signalName: "launch" }
  SignalSpy { id: dismissed; target: picker; signalName: "dismiss" }

  function catalog(history = []) {
    const apps = ["Firefox", "Files", "Finder", "Firestorm", "Film", "First", "Final", "Figma"].map(name => ({
      name, id: name, command: ["example"], keywords: [], genericName: "Example",
      actions: name === "Firefox" ? [{ id: "private", name: "Private window", command: ["example"] }] : []
    }))
    return Search.catalog(apps, history.map(id => ({ id, count: 1 })))
  }

  function init() {
    dark = true
    picker.reducedMotion = true
    picker.width = width
    picker.height = height
    picker.start(catalog(["Firefox", "Files"]))
    launched.clear()
    dismissed.clear()
  }

  function test_fastLaunchAndEmptyHistory() {
    picker.start(catalog())
    picker.reducedMotion = false
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    keyClick(Qt.Key_F)
    keyClick(Qt.Key_X)
    keyClick(Qt.Key_Return)
    compare(launched.count, 1)
    compare(launched.signalArguments[0][0].id, "Firefox")
    keyClick(Qt.Key_Z)
    keyClick(Qt.Key_Return)
    compare(launched.count, 1)
    keyClick(Qt.Key_Escape)
    compare(dismissed.count, 1)
  }

  function test_reopenReadyBeforeFirstFrame() {
    const apps = catalog(["Firefox", "Files", "Finder", "Firestorm", "Film", "First"])
    const surface = findChild(picker, "pickerSurface")
    picker.reducedMotion = false
    keyClick(Qt.Key_F)
    tryCompare(surface, "height", picker.height)
    picker.prepare(apps)
    compare(picker.opacity, 0)
    compare(picker.choices.length, 6)
    compare(surface.height, picker.header + picker.shelfHeight)
    picker.start(apps)
    // No wait for an animation, callLater or another frame before typing.
    compare(picker.opacity, 1)
    compare(surface.height, picker.header + picker.shelfHeight)
    keyClick(Qt.Key_G)
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].id, "Figma")
  }

  function test_shelfAndKeyboardActions() {
    keyClick(Qt.Key_Right)
    compare(picker.current.id, "Files")
    keyClick(Qt.Key_Menu)
    verify(!picker.actionApp)
    keyClick(Qt.Key_Left)
    keyClick(Qt.Key_F10, Qt.ShiftModifier)
    compare(picker.current.action, "private")
    keyClick(Qt.Key_Escape)
    verify(!picker.expanded)
    compare(dismissed.count, 0)
    keyClick(Qt.Key_Menu)
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].action, "private")
  }

  function visibleHints() {
    return picker.Overlay.overlay.children.filter(child => child.visible && child.width > 0)
  }

  function test_shelfHintsFollowInteraction() {
    mouseMove(picker, 20, 200)
    wait(Design.motion.tooltipDelay + 100)
    compare(visibleHints().length, 0)
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].id, "Firefox")

    keyClick(Qt.Key_Right)
    tryVerify(() => visibleHints().length === 1)
    verify(visibleHints()[0].y > picker.header + 48)
    mouseMove(picker, 224, 90)
    mouseMove(picker, 228, 90)
    tryVerify(() => visibleHints().length === 1 && visibleHints()[0].x < picker.width / 2)
    compare(picker.current.id, "Files")

    // Opening under a stationary pointer must not show the previous hint.
    picker.start(catalog(["Firefox", "Files"]))
    wait(Design.motion.tooltipDelay + 100)
    compare(visibleHints().length, 0)
    keyClick(Qt.Key_Right)
    keyClick(Qt.Key_F)
    keyClick(Qt.Key_Backspace)
    wait(Design.motion.tooltipDelay + 100)
    compare(visibleHints().length, 0)
  }

  function test_filterAndNavigate() {
    dark = false
    picker.width = 300
    picker.height = 234
    keyClick(Qt.Key_F)
    compare(picker.current.id, "Firefox")
    keyClick(Qt.Key_J, Qt.ControlModifier)
    compare(picker.current.id, "Files")
    keyClick(Qt.Key_K, Qt.ControlModifier)
    compare(picker.current.id, "Firefox")
    for (let i = 0; i < 10; i++) keyClick(Qt.Key_Down)
    compare(picker.selected, 7)
    keyClick(Qt.Key_I)
    compare(picker.selected, 0)
    keyClick(Qt.Key_R)
    keyClick(Qt.Key_E)
    compare(picker.current.id, "Firefox")
    keyClick(Qt.Key_A, Qt.ControlModifier)
    keyClick(Qt.Key_Backspace)
    verify(!picker.expanded)
    compare(picker.choices.length, 2)
  }

  function test_mouseAndDismissal() {
    waitForRendering(picker)
    mouseClick(picker, 228, 92, Qt.RightButton)
    compare(picker.current.action, "private")
    waitForRendering(picker)
    mouseClick(picker, 100, 90)
    compare(launched.signalArguments[0][0].action, "private")
    keyClick(Qt.Key_Escape)
    mouseClick(picker, 20, 230)
    compare(dismissed.count, 1)
    mouseClick(picker, 485, 32)
    compare(dismissed.count, 2)
  }

  function test_resultActionsAndStaleSelection() {
    keyClick(Qt.Key_F)
    waitForRendering(picker)
    mouseClick(picker, 480, 96)
    compare(picker.current.action, "private")
    keyClick(Qt.Key_Escape)
    compare(picker.current.id, "Firefox")
    verify(picker.searching)
    picker.error = "Application no longer available"
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    keyClick(Qt.Key_Down)
    compare(picker.error, "")
    compare(picker.current.id, "Files")
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].id, "Files")
  }
}

import QtQuick
import QtQuick.Controls
import QtTest
import ".."
import "../plugins"
import "../DesignTokens.js" as Design
import "../ApplicationSearch.js" as Search
import "../PickerActions.js" as Actions

TestCase {
  id: test
  name: "ApplicationPicker"
  visible: true
  when: windowShown
  width: 520
  height: 354
  property bool dark: true
  readonly property var input: findChild(picker, "pickerInput")
  readonly property var modeIcon: findChild(picker, "pickerModeIcon")
  QtObject {
    id: clips
    property int serial: 0
    property string action
    property string key
    signal changed(string action)
    signal listed(int id, var rows)
    function list() { return ++serial }
    function change(op, target) { action = op; key = target }
  }

  ApplicationPickerView {
    id: picker
    controller: Object.assign({}, Design.palette(test.dark), {
      fontFamily: "Sans", clipboardService: clips, icon: name => Qt.resolvedUrl("../../lucide/svg/" + name + ".svg")
    })
    iconPath: () => ""
    reducedMotion: true
    registry: PickerRegistry {
      Calculator { id: calculator }
      PickerPlugin {
        id: lookup
        name: "Lookup"
        keyword: "find"
        description: "Search files"
        icon: "copy"
        property string lastQuery
        property var reply
        property int cancellations: 0
        matchesGlobal: text => text === "fire" || text === "restart"
        query: (text, respond) => {
          lookup.lastQuery = text
          lookup.reply = respond
          return () => { ++lookup.cancellations }
        }
        activate: () => {}
      }
      AiPlugin { id: ai; research: false }
      AiPlugin { id: researchPlugin; research: true }
      ClipboardPlugin { service: clips; active: picker.registry.prefix === "clip:" }
      SessionActions {}
    }
  }
  SignalSpy { id: submitted; target: ai; signalName: "submit" }
  SignalSpy { id: searched; target: researchPlugin; signalName: "submit" }
  SignalSpy { id: copied; target: calculator; signalName: "copyRequested" }
  SignalSpy { id: launched; target: picker; signalName: "launch" }
  SignalSpy { id: dismissed; target: picker; signalName: "dismiss" }

  Component {
    id: duplicates
    PickerRegistry {
      Calculator {}
      Calculator { name: "Same keyword"; aliases: ["!"] }
      Calculator { name: "Same alias"; keyword: "other" }
    }
  }

  function test_duplicatePrefixesRejectEntirePlugin() {
    ignoreWarning("Invalid or duplicate picker prefix for Same keyword")
    ignoreWarning("Invalid or duplicate picker prefix for Same alias")
    const registry = createTemporaryObject(duplicates, test)
    registry.update(":")
    compare(registry.rows.length, 1)
    registry.update("!2")
    compare(registry.prefix, "")
    registry.update("other:2")
    compare(registry.prefix, "")
    registry.update("=2")
    compare(registry.plugin.name, "Calculator")
  }

  Component {
    id: concurrent
    PickerRegistry {
      Calculator { keyword: "first" }
      Calculator { keyword: "second"; aliases: [] }
      Calculator { keyword: "broken"; aliases: []; query: () => { throw new Error("broken") } }
    }
  }

  function test_concurrentProviders() {
    const registry = createTemporaryObject(concurrent, test)
    const replies = []
    const cancelled = []
    for (const key of ["first:", "second:"]) {
      registry.routes.get(key).query = (text, respond) => {
        replies.push(respond)
        return () => cancelled.push(key)
      }
    }
    registry.update("1+2")
    compare(replies.length, 2)
    replies[1]([{name: "B"}])
    replies[0]([{name: "A"}, {name: "A2"}, {name: "A3"}, {name: "A4"}])
    compare(registry.globalResult.rows.map(row => row.name), ["A", "A2", "A3", "B"])
    verify(!registry.failed)
    verify(!registry.pendingGlobal)
    registry.update("2+3")
    registry.clear()
    compare(cancelled, ["first:", "second:"])
    replies[2]([{name: "stale"}])
    compare(registry.globalResult.rows, [])
  }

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
    picker.questions = []
    picker.width = width
    picker.height = height
    picker.start(catalog(["Firefox", "Files"]))
    launched.clear()
    dismissed.clear()
    copied.clear()
    lookup.cancellations = 0
    lookup.globalSearch = false
    submitted.clear()
    searched.clear()
  }

  function test_unifiedCalculator() {
    input.text = "125 * 1.23"
    compare(picker.choices.length, 1)
    compare(picker.current.provider, calculator)
    compare(picker.current.name, "153.75")
    keyClick(Qt.Key_Menu)
    compare(picker.current.operation, "complete")
    keyClick(Qt.Key_Return)
    compare(picker.registry.prefix, "calc:")
    compare(input.text, "153.75")
  }

  function test_unifiedSession() {
    lookup.globalSearch = true
    input.text = "restart"
    const late = lookup.reply
    keyClick(Qt.Key_Return)
    late([{name: "late", confidence: "high"}])
    compare(picker.current.name, "Confirm reboot")
    compare(lookup.cancellations, 1)
    picker.handleKey({key: Qt.Key_Return, modifiers: 0, isAutoRepeat: true})
    keyClick(Qt.Key_Escape)
    compare(picker.current.confirm, true)
    keyClick(Qt.Key_Return)
    input.text = "sign out"
    keyClick(Qt.Key_Return)
    compare(picker.current.name, "Confirm logout")
    input.text = "power off"
    keyClick(Qt.Key_Return)
    compare(picker.current.name, "Confirm shutdown")
    compare(launched.count, 0)
    keyClick(Qt.Key_Return)
    const result = launched.signalArguments[0][0]
    compare(result.action, "shutdown")
    compare(result.provider.keyword, "session")
    input.text = "sleep"
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[1][0].action, "suspend")
  }

  function test_selectionUpdatesFooterWithoutMovingRows() {
    lookup.globalSearch = true
    lookup.name = "System Settings"
    input.text = "fire"
    lookup.reply([{name: "Wi-Fi", detail: "Connectivity", confidence: "high"},
      {name: "Suggest stronger saved Wi-Fi", confidence: "high"}])
    picker.select(0)
    const list = findChild(picker, "pickerResults")
    tryVerify(() => !!list.itemAtIndex(2))
    const footer = findChild(picker, "pickerDetail")
    const second = list.itemAtIndex(1)
    const y = second.y
    compare(footer.text, "System Settings · Connectivity")
    verify(footer.visible)
    keyClick(Qt.Key_Down)
    compare(footer.text, "System Settings")
    compare(second.y, y)
    compare(second.height, list.itemAtIndex(0).height)
    keyClick(Qt.Key_Down)
    compare(footer.text, "Example")
    lookup.name = "Lookup"
  }

  function test_arrowScrollAndReversal() {
    const list = findChild(picker, "pickerResults")
    picker.height = picker.header + picker.heightForRows(3) + Design.panel.padding
    keyClick(Qt.Key_F)
    tryVerify(() => !!list.itemAtIndex(2))
    picker.reducedMotion = false
    const start = list.originY
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Down)
    compare(list.contentY, start)
    keyClick(Qt.Key_Down)
    compare(picker.selected, 3)
    verify(list.contentY < start + picker.rowHeight)
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Up)
    compare(picker.selected, 3)
    tryCompare(list, "contentY", start + picker.rowHeight)
    for (let i = 0; i < 5; ++i) keyClick(Qt.Key_Down)
    compare(picker.selected, 7)
    tryCompare(list, "contentY", start + picker.rowHeight * 5)
    picker.reducedMotion = true
    for (let i = 0; i < 7; ++i) keyClick(Qt.Key_Up)
    compare(list.contentY, start)
  }

  function test_unifiedLateResults() {
    lookup.globalSearch = true
    input.text = "fire"
    compare(picker.current.name, "Firefox")
    keyClick(Qt.Key_Down)
    lookup.reply([{ name: "late", confidence: "high" }])
    compare(picker.choices[0].name, "late")
    compare(picker.current.name, "Firestorm")
    input.text = "fir"
    input.text = "fire"
    keyClick(Qt.Key_Menu)
    lookup.reply([{name: "other", confidence: "high"}])
    compare(picker.current.name, "Private window")
    keyClick(Qt.Key_Escape)
    compare(picker.current.name, "Firefox")
    input.text = "fir"
    input.text = "fire"
    input.text = ":"
    lookup.reply([{name: "stale"}])
    compare(lookup.cancellations, 1)
    compare(picker.registry.globalResult.rows.length, 0)
  }

  function test_reuseShelfAndResultRows() {
    const shelfItem = findChild(picker, "pickerShortcut0")
    verify(shelfItem)
    const list = findChild(picker, "pickerResults")
    input.text = "fi"
    compare(list.count, 8)
    waitForRendering(list)
    const first = list.itemAtIndex(0)
    verify(first)
    input.text = "fir"
    compare(list.count, 4)
    verify(list.itemAtIndex(0) === first)
    input.text = "fi"
    compare(list.count, 8)
    verify(list.itemAtIndex(0) === first)
    picker.select(7)
    tryVerify(() => !!list.itemAtIndex(7))
    compare(list.itemAtIndex(7).choice, picker.choices[7])
    input.clear()
    compare(list.count, 0)
    compare(picker.choices.length, 2)
    verify(findChild(picker, "pickerShortcut0") === shelfItem)
  }

  function test_recycledRowsDropPreviousChoices() {
    const list = findChild(picker, "pickerResults")
    input.text = "find: one"
    lookup.reply(Array.from({length: 40}, (_, i) => ({name: "Result " + i})))
    waitForRendering(list)
    picker.select(39)
    tryVerify(() => !!list.itemAtIndex(39))
    const last = list.itemAtIndex(39)
    compare(last.name, "Result 39")
    input.text = "two"
    compare(list.count, 0)
    tryVerify(() => !last || last.choice === null)
    lookup.reply([{name: "Replacement"}])
    tryVerify(() => !!list.itemAtIndex(0))
    compare(list.itemAtIndex(0).name, "Replacement")
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].name, "Replacement")
  }

  SignalSpy { id: updates; target: picker; signalName: "matchesChanged" }
  function test_synchronousResultsPublishedTogether() {
    input.text = "rest"
    updates.clear()
    input.text = "resta"
    compare(updates.count, 1)
    compare(picker.current.action, "reboot")
    input.text = ":"
    updates.clear()
    input.text = ":cal"
    compare(updates.count, 1)
    compare(picker.current.completion, "calc: ")
  }

  function test_sessionConfirmation() {
    input.text = "session:"
    compare(picker.choices.map(row => row.action), ["lock", "suspend", "reboot", "shutdown", "logout"])
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    compare(picker.current.name, "Confirm reboot")
    input.text = "power off"
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    compare(picker.current.name, "Confirm shutdown")
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].action, "shutdown")
    input.text = "sleep"
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[1][0].action, "suspend")
  }

  function test_switchPickerShortcuts() {
    const fades = []
    function trackOpacity() { fades.push(picker.opacity) }
    picker.opacityChanged.connect(trackOpacity)
    input.text = "browser"
    keyClick(Qt.Key_C, Qt.MetaModifier | Qt.ControlModifier)
    picker.opacityChanged.disconnect(trackOpacity)
    compare(fades.length, 0)
    compare(picker.registry.prefix, "clip:")
    compare(input.text, "")
    input.text = "note"
    keyClick(Qt.Key_D, Qt.MetaModifier)
    compare(picker.registry.prefix, "")
    compare(input.text, "")
    verify(input.activeFocus)
  }

  function test_truncatedClipboardEntryHasNoTooltip() {
    picker.complete({completion: "clip:"})
    clips.listed(clips.serial, [{key: "note", name: "Long clipboard entry ".repeat(10), kind: "text", detail: "Text"}])
    compare(picker.current.key, "note")
    wait(Design.motion.tooltipDelay + 100)
    compare(visibleHints().length, 0)
  }

  function test_clipboard() {
    const song = {key: "track", name: "Song", terms: "audio", kind: "file"}
    const note = {key: "note", name: "Note", kind: "text"}
    picker.complete({completion: "clip:"})
    compare(input.text, "")
    const first = clips.serial
    input.text = "audio song"
    clips.listed(first, [note, song])
    compare(picker.current.key, "track")
    input.clear()
    compare(clips.serial, first)
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_P, Qt.ControlModifier)
    compare(clips.action, "pin")
    compare(clips.key, "track")
    clips.changed("pin")
    clips.listed(first, [note])
    compare(picker.choices.length, 0)
    clips.listed(clips.serial, [song, note])
    compare(picker.current.key, "track")
    keyClick(Qt.Key_Delete, Qt.ControlModifier)
    compare(clips.action, "delete")
    clips.changed("delete")
    clips.listed(clips.serial, [note])
    compare(picker.current.key, "note")
    keyClick(Qt.Key_Backspace)
    compare(picker.registry.prefix, "")
  }

  function test_aiDelivery() {
    input.text = "ai:"
    keyClick(Qt.Key_Return)
    input.text = "question"
    compare(submitted.count, 0)
    keyClick(Qt.Key_Return)
    compare(Array.from(submitted.signalArguments[0]), ["question", false, "inline"])
    picker.start(catalog([]))
    input.text = "ask: latest"
    compare(searched.count, 0)
    keyClick(Qt.Key_Return, Qt.ControlModifier)
    keyClick(Qt.Key_Return, Qt.ShiftModifier)
    compare(Array.from(searched.signalArguments[0]), ["latest", true, "tool"])
    compare(Array.from(searched.signalArguments[1]), ["latest", true, "notify"])
    compare(launched.count, 0)
  }

  function test_aiHistory() {
    picker.questions = [
      { question: "How now?", prefix: "ask:" },
      { question: "Other", prefix: "ai:" },
      { question: "how then?", prefix: "ai:" }
    ]
    input.text = "ai: hOW"
    keyClick(Qt.Key_Up)
    compare(input.text, "How now?")
    compare(picker.registry.prefix, "ask:")
    compare(input.cursorPosition, input.length)
    keyClick(Qt.Key_Up)
    keyClick(Qt.Key_Up)
    compare(input.text, "how then?")
    compare(picker.registry.prefix, "ai:")
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Down)
    compare(input.text, "hOW")
    compare(picker.registry.prefix, "ai:")
    input.clear()
    keyClick(Qt.Key_Up)
    keyClick(Qt.Key_Up)
    compare(input.text, "Other")
    keyClick(Qt.Key_Down)
    compare(submitted.count + searched.count, 0)
    keyClick(Qt.Key_Return, Qt.ShiftModifier)
    compare(Array.from(searched.signalArguments[0]), ["How now?", true, "notify"])
    keyClick(Qt.Key_X)
    keyClick(Qt.Key_Down)
    compare(input.text, "How now?x")
  }

  function test_aiAnswerHistory() {
    input.text = "ask: current"
    picker.questions = [{ question: "current", prefix: "ask:" }, { question: "earlier", prefix: "ai:" }]
    let detached = 0
    picker.answer = { text: "long answer\n".repeat(80), busy: true, detach: () => ++detached }
    keyClick(Qt.Key_PageDown)
    keyClick(Qt.Key_PageUp)
    compare(detached, 0)
    keyClick(Qt.Key_Up)
    compare(detached, 1)
    compare(input.text, "earlier")
    keyClick(Qt.Key_Down)
    compare(input.text, "current")
    compare(picker.registry.prefix, "ask:")
    compare(submitted.count + searched.count, 0)
  }

  function test_aiDetach() {
    dark = false
    picker.width = 300
    input.text = "ai: question"
    let detached = 0
    picker.answer = { text: "partial", busy: true, detach: () => ++detached }
    keyClick(Qt.Key_Return)
    compare(submitted.count, 0)
    keyClick(Qt.Key_A)
    compare(detached, 1)
    compare(picker.answer, null)
    picker.prepare([])
    compare(detached, 1)
  }

  function test_discoverAndCalculate() {
    input.text = ":"
    compare(picker.choices.length, 6)
    keyClick(Qt.Key_Down)
    compare(picker.current.completion, "find: ")
    input.text = ":cal"
    compare(picker.choices.length, 1)
    keyClick(Qt.Key_Return)
    compare(input.text, "")
    compare(input.placeholderText, "")
    compare(modeIcon.source, picker.controller.icon("calculator"))
    verify(picker.expanded)
    verify(input.activeFocus)
    compare(picker.current, null)
    keyClick(Qt.Key_2)
    keyClick(Qt.Key_Plus)
    compare(picker.current, null)
    verify(!picker.registry.failed)
    keyClick(Qt.Key_3)
    compare(picker.current.name, "5")
    keyClick(Qt.Key_Tab)
    compare(input.text, "5")
    keyClick(Qt.Key_0)
    compare(picker.current.value, "50")
    keyClick(Qt.Key_Menu)
    compare(picker.current.operation, "complete")
    keyClick(Qt.Key_Escape)
    compare(launched.count, 0)
    compare(copied.count, 0)
    keyClick(Qt.Key_Return)
    compare(launched.count, 1)
    picker.registry.plugin.activate(launched.signalArguments[0][0])
    compare(copied.signalArguments[0][0], "50")
  }

  function test_aliasAndErrors() {
    dark = false
    picker.width = 300
    input.text = "calc"
    compare(picker.registry.prefix, "")
    input.text = "unknown: 1"
    compare(picker.registry.prefix, "")
    input.text = " CALC: sqrt(9)"
    compare(input.text, "sqrt(9)")
    compare(picker.current.name, "3")
    input.clear()
    keyClick(Qt.Key_Backspace)
    input.text = "=1/0"
    compare(input.text, "1/0")
    verify(picker.registry.failed)
    compare(picker.current, null)
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    input.text = "0.1+0.2"
    compare(picker.current.name, "0.3")
    keyClick(Qt.Key_Tab)
    compare(input.text, "0.3")
    waitForRendering(picker)
    mouseClick(picker, 100, 90)
    compare(launched.signalArguments[0][0].value, "0.3")
    input.clear()
    keyClick(Qt.Key_Backspace)
    verify(!picker.expanded)
    compare(picker.current.id, "Firefox")
  }

  function test_pluginModeWhileTypingAndReopening() {
    for (const key of [Qt.Key_C, Qt.Key_A, Qt.Key_L, Qt.Key_C, Qt.Key_Colon]) keyClick(key)
    compare(input.text, "")
    compare(modeIcon.source, picker.controller.icon("calculator"))
    keyClick(Qt.Key_Space)
    keyClick(Qt.Key_7)
    compare(input.text, "7")
    compare(picker.current.name, "7")
    keyClick(Qt.Key_Backspace)
    compare(input.text, "")
    compare(picker.registry.plugin, calculator)
    input.text = "3"
    input.selectAll()
    keyClick(Qt.Key_Space)
    compare(input.text, "")
    compare(picker.current, null)
    keyClick(Qt.Key_Backspace)
    compare(modeIcon.source, picker.controller.icon("search"))
    compare(picker.current.id, "Firefox")
    keyClick(Qt.Key_Equal)
    compare(input.text, "")
    compare(picker.registry.plugin, calculator)
    picker.start(catalog(["Files"]))
    compare(picker.registry.plugin, null)
    compare(modeIcon.source, picker.controller.icon("search"))
    compare(picker.current.id, "Files")
  }

  function test_lateResults() {
    input.text = "find: a"
    compare(input.text, "a")
    compare(modeIcon.source, picker.controller.icon("copy"))
    compare(lookup.cancellations, 0)
    const first = lookup.reply
    input.text = "ab"
    compare(lookup.cancellations, 1)
    compare(picker.registry.message, "Searching…")
    compare(picker.current, null)
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    lookup.reply([{ name: "abc" }, { name: "abd" }])
    keyClick(Qt.Key_Down)
    first([{ name: "obsolete" }])
    lookup.reply([{ name: "second reply" }])
    compare(picker.current.name, "abd")
    input.text = "calc: abc"
    compare(lookup.lastQuery, "calc: abc")
    const late = lookup.reply
    input.clear()
    keyClick(Qt.Key_Backspace)
    input.text = "=42"
    late([], "Failed", true)
    compare(picker.current.name, "42")
    verify(!picker.registry.failed)
    input.clear()
    keyClick(Qt.Key_Backspace)
    input.text = "find: x"
    picker.prepare(catalog(["Files"]))
    lookup.reply([{ name: "late" }])
    compare(lookup.cancellations, 4)
    compare(picker.current.id, "Files")
  }

  function test_invalidPluginResultsCannotLaunch() {
    input.text = "find: broken"
    lookup.reply([null])
    verify(picker.registry.failed)
    keyClick(Qt.Key_Return)
    compare(launched.count, 0)
    input.clear()
    keyClick(Qt.Key_Backspace)
    input.text = "firefox"
    verify(!picker.registry.failed)
    compare(picker.current.id, "Firefox")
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

  function test_clearMorphsBackToShelf() {
    const shelf = findChild(picker, "pickerShelf")
    const list = findChild(picker, "pickerResults")
    const surface = findChild(picker, "pickerSurface")
    picker.reducedMotion = false
    keyClick(Qt.Key_F)
    tryCompare(shelf, "visible", false)
    const count = list.count
    const width = list.width
    const height = list.height
    const frame = picker.shelfFrame
    verify(frame.left.join > frame.left.turn)
    verify(frame.right.join < frame.right.turn)
    compare(frame.left.neck - frame.left.edge, frame.right.edge - frame.right.neck)
    compare(list.parent.width, width)
    verify(count > picker.shelfApps.length)
    keyClick(Qt.Key_Backspace)
    compare(list.count, count)
    compare(list.height, height)
    verify(!list.enabled)
    verify(shelf.opacity < 1)
    verify(surface.height > picker.header + picker.shelfHeight)
    tryCompare(shelf, "opacity", 1)
    compare(list.count, 0)
    compare(list.width, width)
    verify(list.parent.width < width)
    tryCompare(surface, "height", picker.header + picker.shelfHeight)
  }

  function test_reopenReadyBeforeFirstFrame() {
    const apps = catalog(["Firefox", "Files", "Finder", "Firestorm", "Film", "First"])
    const surface = findChild(picker, "pickerSurface")
    picker.reducedMotion = false
    keyClick(Qt.Key_F)
    tryCompare(surface, "height", picker.height)
    picker.prepare(apps)
    compare(picker.opacity, 0)
    compare(picker.choices.length, 5)
    compare(surface.height, picker.header + picker.shelfHeight)
    picker.start(apps)
    // No wait for an animation, callLater or another frame before typing.
    compare(picker.opacity, 1)
    compare(surface.height, picker.header + picker.shelfHeight)
    keyClick(Qt.Key_G)
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].id, "Figma")
  }

  function test_fileCopyActions() {
    const row = {name: "file #1", url: "file:///tmp/file%20%231", parentUrl: "file:///tmp"}
    const actions = Actions.menu(row, {keyword: "file"}, "")
    const copy = actions.find(item => item.name === "Copy file")
    compare(copy.operation, "copyFile")
    compare(copy.value, row.url)
    compare(actions.find(item => item.operation === "quickShare").value, row.url)
    const clip = Actions.menu({key: "saved"}, {keyword: "clip"}, "")
    compare(clip.find(item => item.name === "Quick Share").value, "saved")
    compare(actions.find(item => item.name === "Copy absolute path").value, "/tmp/file #1")
    row.directory = true
    verify(!Actions.menu(row, {keyword: "file"}, "").some(item => item.operation === "quickShare"))
    verify(Actions.menu(row, {keyword: "file"}, "").some(item => item.name === "Copy folder"))
  }

  function test_pluginActions() {
    input.text = "ai: test question"
    keyClick(Qt.Key_O, Qt.ControlModifier)
    compare(picker.current.value, "tool")
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Return)
    compare(Array.from(submitted.signalArguments[0]), ["test question", false, "notify"])
    verify(!picker.actionApp)
    picker.start(catalog())
    input.text = "clip:"
    clips.listed(clips.serial, [{key:"stable", name:"Note", kind:"text"}])
    keyClick(Qt.Key_O, Qt.ControlModifier)
    compare(input.placeholderText, "Secondary Options")
    keyClick(Qt.Key_Down)
    keyClick(Qt.Key_Return)
    compare(clips.action, "delete")
    compare(clips.key, "stable")
  }

  function test_shelfAndKeyboardActions() {
    keyClick(Qt.Key_Right)
    compare(picker.current.id, "Files")
    keyClick(Qt.Key_Menu)
    compare(picker.current.value, "Files")
    keyClick(Qt.Key_Escape)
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

  Component {
    id: documentComponent
    PickerDocumentIcon { width: 24; height: 24; filename: "" }
  }

  function test_documentIcons() {
    const icon = createTemporaryObject(documentComponent, test)
    for (const [filename, label] of [
      ["report.v2.DocX", "DOC"], ["budget.xlsx", "XLS"], ["slides.pptx", "PPT"],
      ["notes.odt", "ODT"], ["data.csv", "CSV"], ["README.markdown", "MD"],
      ["draft.txt", "TXT"], ["photo.jpg", ""], ["DOC", ""], ["", ""]
    ]) {
      icon.filename = filename
      compare(icon.label, label)
      compare(icon.visible, !!label)
    }
  }

  function visibleHints() {
    return picker.Overlay.overlay.children.filter(child => child.visible && child.width > 0)
  }

  function test_shelfNumberShortcuts() {
    keyClick(Qt.Key_3, Qt.ControlModifier)
    compare(launched.count, 0)

    const apps = ["Finder", "Files", "Firefox", "Film", "First", "Fish"]
    picker.start(catalog(apps))
    compare(picker.shelfApps.length, 5)
    for (let i = 0; i < 5; ++i) {
      const label = findChild(picker, "pickerShortcut" + i)
      verify(!label.visible)
      keyPress(Qt.Key_Control)
      verify(label.visible)
      compare(label.text, "Ctrl+" + (i + 1))
      verify(label.mapToItem(picker, 0, label.height).y <= picker.surfaceHeight)
      keyRelease(Qt.Key_Control)
      verify(!label.visible)
      keyClick(Qt.Key_1 + i, Qt.ControlModifier)
      compare(launched.count, i + 1)
      compare(launched.signalArguments[i][0].id, apps[i])
    }
    picker.width = 200
    compare(findChild(picker, "pickerShortcut4").text, "5")
    keyClick(Qt.Key_6, Qt.ControlModifier)
    keyClick(Qt.Key_F)
    keyClick(Qt.Key_1, Qt.ControlModifier)
    compare(launched.count, 5)
  }

  function test_shelfHintsFollowInteraction() {
    mouseMove(picker, 20, 200)
    wait(Design.motion.tooltipDelay + 100)
    compare(visibleHints().length, 0)
    keyClick(Qt.Key_Return)
    compare(launched.signalArguments[0][0].id, "Firefox")

    keyClick(Qt.Key_Right)
    tryVerify(() => visibleHints().length === 1)
    // The X11 window mask ends at the shelf. Keep the hint above the icons.
    const hint = visibleHints()[0]
    const top = hint.mapToItem(picker, 0, 0).y
    verify(top >= 0 && top + hint.height <= picker.header + 8, `${top} + ${hint.height}, header ${picker.header}`)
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
    keyClick(Qt.Key_O, Qt.ControlModifier)
    compare(picker.current.operation, "copy")
    keyClick(Qt.Key_Escape)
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
    const list = findChild(picker, "pickerResults")
    mouseClick(list, list.width - 24, picker.rowHeight / 2)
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

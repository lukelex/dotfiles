import QtQuick

QtObject {
  id: edits
  required property var preferences
  required property bool active
  property var undoStack: []
  property var redoStack: []
  property var pending: null
  property string message: ""
  function clearFeedback() {
    if (pending) pending.leftPage = true
    message = ""
  }
  readonly property bool ready: active && !preferences.busy && !pending
  readonly property var last: undoStack[undoStack.length - 1]
  readonly property var next: redoStack[redoStack.length - 1]
  readonly property bool canUndo: ready && !!last && preferences.matches(last.changes)
  readonly property bool canRedo: ready && !!next && preferences.matches(next.previous)

  onActiveChanged: if (!active) {
    pending = null
    undoStack = []
    redoStack = []
    message = ""
  }
  function edit(field, value) {
    const previous = preferences.value(field.key, undefined)
    if (previous === value || previous === undefined) return
    saveEdit(field.label + " saved", { [field.key]: previous }, { [field.key]: value })
  }
  function saveEdit(label, previous, changes) {
    return submit({ label, previous, changes }, "save")
  }
  function undo() { if (canUndo) submit(last, "undo") }
  function redo() { if (canRedo) submit(next, "redo") }
  function submit(entry, action) {
    const backwards = action === "undo"
    const expected = backwards ? entry.changes : entry.previous
    const target = backwards ? entry.previous : entry.changes
    if (!ready || !preferences.guardedEdit(expected, target)) return false
    pending = { entry, action, target }
    message = "Saving…"
    return true
  }
  property Connections observer: Connections {
    target: edits.preferences
    function onBusyChanged() {
      // Readback can immediately enqueue a live apply.
      if (!edits.preferences.busy && edits.pending) Qt.callLater(edits.finish)
    }
  }
  function finish() {
    if (preferences.busy || !pending) return
    const { entry, action, target, leftPage } = pending
    pending = null
    if (preferences.error || !preferences.matches(target)) {
      message = "Could not confirm the change."
      return
    }
    if (action === "undo") {
      undoStack = undoStack.slice(0, -1)
      redoStack = redoStack.concat([entry])
      message = leftPage ? "" : "Change undone"
    } else {
      undoStack = undoStack.concat([entry]).slice(-20)
      redoStack = action === "redo" ? redoStack.slice(0, -1) : []
      message = leftPage ? "" : action === "redo" ? "Change restored" : entry.label
    }
  }
}

import QtQuick

QtObject {
  id: edits
  required property var preferences
  required property bool active
  property bool paused: false
  onPausedChanged: {
    if (paused) dismissUndo.stop()
    else if (savedEdit) dismissUndo.restart()
  }
  onActiveChanged: if (!active) {
    pendingEdit = null
    savedEdit = null
  }
  property var pendingEdit: null
  property var savedEdit: null
  function edit(field, value) {
    const previous = preferences.value(field.key, undefined)
    if (previous === value || previous === undefined) return
    saveEdit(field.label + " saved", { [field.key]: previous }, { [field.key]: value })
  }
  function saveEdit(message, previous, changes) {
    if (pendingEdit || !preferences.guardedEdit(previous, changes)) return
    savedEdit = null
    pendingEdit = { message, previous, changes }
  }
  property Connections observer: Connections {
    target: edits.preferences
    function onBusyChanged() {
      if (edits.preferences.busy || !edits.pendingEdit) return
      // A readback can immediately enqueue an apply action.
      Qt.callLater(edits.finishEdit)
    }
  }
  function finishEdit() {
    const prefs = preferences
    if (prefs.busy || !pendingEdit) return
    const change = pendingEdit
    pendingEdit = null
    if (active && !prefs.error && prefs.matches(change.changes)) {
      savedEdit = change
      dismissUndo.restart()
    }
  }
  property Timer dismissUndo: Timer {
    interval: 8000
    onTriggered: edits.savedEdit = null
  }
}

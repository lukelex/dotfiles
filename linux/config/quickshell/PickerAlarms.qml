pragma ComponentBehavior: Bound

import QtQml
import QtQuick.LocalStorage

QtObject {
  id: alarms
  property var database: null
  property var pending: []
  property bool ready: false
  signal expired(string kind, string label)
  signal failure(string message)

  // One transaction per user action or due batch. Keep the sorted snapshot
  // in memory so typing, opening the picker and idle clock checks do no I/O.
  function change(write) {
    let snapshot = []
    try {
      database.transaction(tx => {
        write(tx)
        const rows = tx.executeSql("SELECT id, kind, due, label FROM alarms ORDER BY due, id").rows
        for (let i = 0; i < rows.length; ++i) snapshot.push(rows.item(i))
      })
    } catch (_) {
      failure("Could not update timers and reminders")
      return false
    }
    pending = snapshot
    ready = true
    arm()
    return true
  }

  function schedule(kind, spec) {
    const now = Date.now()
    const due = spec.due || now + spec.delay
    if (!Number.isSafeInteger(due) || due <= now) {
      failure("Choose a future time")
      return
    }
    change(tx => tx.executeSql("INSERT INTO alarms(kind, due, label) VALUES(?, ?, ?)", [kind, due, spec.label]))
  }

  function cancel(id) {
    change(tx => tx.executeSql("DELETE FROM alarms WHERE id = ?", [id]))
  }

  function arm() {
    wake.stop()
    if (!pending.length) return
    // Recheck wall time after suspend and clock changes, only while needed.
    wake.interval = Math.max(1, Math.min(60000, pending[0].due - Date.now()))
    wake.start()
  }

  function check() {
    const now = Date.now()
    if (!pending.length || pending[0].due > now) return arm()
    const due = []
    const committed = change(tx => {
      const rows = tx.executeSql("SELECT kind, label FROM alarms WHERE due <= ? ORDER BY due, id", [now]).rows
      for (let i = 0; i < rows.length; ++i) due.push(rows.item(i))
      tx.executeSql("DELETE FROM alarms WHERE due <= ?", [now])
    })
    if (committed) {
      for (const item of due) expired(item.kind, item.label)
    } else {
      wake.interval = 60000
      wake.restart()
    }
  }

  readonly property Timer wake: Timer { onTriggered: alarms.check() }
  Component.onCompleted: {
    try {
      database = LocalStorage.openDatabaseSync("dotfiles.picker.alarms", "1.0", "Timers and reminders", 1048576)
      change(tx => {
        tx.executeSql("CREATE TABLE IF NOT EXISTS alarms (id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT NOT NULL CHECK(kind IN ('timer','rem')), due INTEGER NOT NULL, label TEXT NOT NULL)")
        tx.executeSql("CREATE INDEX IF NOT EXISTS alarms_due ON alarms(due)")
      })
    } catch (_) {
      console.warn("Timer and reminder storage is unavailable")
    }
  }
}

import QtQml
import QtQuick.LocalStorage

QtObject {
  id: history
  property var database: null
  property var entries: []
  property bool remember: false
  property int limit: 100
  readonly property var limits: [10, 25, 50, 100, 250, 500]
  property string error: ""
  readonly property bool available: database !== null
  // The toggle and retention limit belong to this machine's private archive.
  // Publish changes only after the corresponding transaction commits.
  function commit(write) {
    try {
      database.transaction(write)
      error = ""
      return true
    } catch (_) {
      error = "Could not update AI question history."
      return false
    }
  }

  function trim(tx, count) {
    tx.executeSql("DELETE FROM questions WHERE id IN (SELECT id FROM questions ORDER BY id DESC LIMIT -1 OFFSET ?)", [count])
  }

  function configure(enabled, count) {
    if (!limits.includes(count)) return
    if (commit(tx => {
      tx.executeSql("UPDATE policy SET remember = ?, capacity = ?", [enabled ? 1 : 0, count])
      trim(tx, count)
    })) {
      remember = enabled
      limit = count
      entries = entries.slice(0, count)
    }
  }

  function clear() {
    if (commit(tx => tx.executeSql("DELETE FROM questions"))) entries = []
  }

  function record(question, prefix) {
    if (!remember || !question || question.length > 8000 || !["ai:", "ask:"].includes(prefix)) return
    if (commit(tx => {
      tx.executeSql("INSERT OR REPLACE INTO questions(question, prefix) VALUES (?, ?)", [question, prefix])
      trim(tx, limit)
    })) entries = [{question, prefix}].concat(entries.filter(item => item.question !== question)).slice(0, limit)
  }

  Component.onCompleted: {
    try {
      const db = LocalStorage.openDatabaseSync("dotfiles.picker.questions", "1.0", "AI question history", 1048576)
      const snapshot = []
      let policy
      db.transaction(tx => {
        tx.executeSql("CREATE TABLE IF NOT EXISTS policy (id INTEGER PRIMARY KEY CHECK(id = 1), remember INTEGER NOT NULL, capacity INTEGER NOT NULL)")
        tx.executeSql("INSERT OR IGNORE INTO policy VALUES (1, 1, 100)")
        policy = tx.executeSql("SELECT remember, capacity FROM policy").rows.item(0)
        if (!limits.includes(policy.capacity)) throw new Error("Invalid retention limit")
        tx.executeSql("CREATE TABLE IF NOT EXISTS questions (id INTEGER PRIMARY KEY AUTOINCREMENT, question TEXT UNIQUE NOT NULL, prefix TEXT NOT NULL CHECK(prefix IN ('ai:', 'ask:')))")
        const rows = tx.executeSql("SELECT question, prefix FROM questions ORDER BY id DESC LIMIT ?", [policy.capacity]).rows
        for (let i = 0; i < rows.length; ++i) snapshot.push(rows.item(i))
      })
      database = db
      limit = policy.capacity
      remember = policy.remember === 1
      entries = snapshot
    } catch (_) {
      error = "AI question history is unavailable."
    }
  }
}

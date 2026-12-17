import QtQuick

Repeater {
  required property var entries
  required property string key
  model: ListModel { id: records; dynamicRoles: true }
  onEntriesChanged: if (key && entries) sync()
  Component.onCompleted: sync()

  // Keep surviving rows in place even when lsblk changes enumeration order.
  function sync() {
    const remaining = new Map(entries.map(entry => [entry[key], entry]))
    for (let i = records.count - 1; i >= 0; --i) {
      const old = records.get(i).entry
      const next = remaining.get(old[key])
      if (!next)
        records.remove(i)
      else if (JSON.stringify(old) !== JSON.stringify(next))
        records.setProperty(i, "entry", next)
      remaining.delete(old[key])
    }
    for (const entry of remaining.values())
      records.append({ entry: entry })
  }
}

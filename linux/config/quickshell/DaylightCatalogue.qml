pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

Item {
  id: catalogue
  visible: false
  required property bool active
  required property string studio
  required property var scenes
  required property var requested
  required property int pixels
  property var entries: null
  property var images: ({})
  property string problem: ""
  readonly property bool busy: metadata.running || pictures.running || delay.running
  readonly property string size: pixels > 640 ? "960x540" : pixels > 480 ? "640x360" : pixels > 320 ? "480x270" : "320x180"
  readonly property string batch: active && entries ? JSON.stringify([size, requested]) : ""
  function key(id) { return id === "alpine-lake" ? "" : "scene:" + id }
  function load() {
    if (!active || metadata.running) return
    problem = ""
    metadata.command = ["timeout", "-k", "2", "5", studio, "scenes", "--json"]
    metadata.running = true
  }
  // A desktop refresh can replace the previous release's scene list after opening.
  readonly property string sceneList: active ? JSON.stringify(scenes) : ""
  onSceneListChanged: {
    if (active) load()
    else { entries = null; images = {}; problem = "" }
  }
  Process {
    id: metadata
    stdout: StdioCollector { id: output }
    onExited: (code, status) => {
      if (!catalogue.active) return
      try {
        const obj = JSON.parse(output.text)
        if (code || status || obj.version !== 1 || !Array.isArray(obj.categories)
            || !Array.isArray(obj.scenes) || obj.scenes.length !== catalogue.scenes.length) throw Error()
        const groups = new Map(obj.categories.map(c => [c.id, {id: c.id, name: c.name, keys: []}]))
        if (groups.size !== obj.categories.length) throw Error()
        const remaining = new Set(catalogue.scenes)
        const byKey = {}
        const alphabetical = []
        for (const row of obj.scenes) {
          const source = catalogue.key(row.id)
          if (!remaining.delete(source) || typeof row.name !== "string"
              || !Array.isArray(row.categories) || !row.categories.length
              || !row.categories.every(id => groups.has(id))) throw Error()
          if (row.featured) groups.get(row.categories[0]).keys.push(source)
          row.searchText = (row.name + " " + (row.location ?? "")).toLowerCase()
          byKey[source] = row
          alphabetical.push(source)
        }
        alphabetical.sort((a, b) => byKey[a].name.localeCompare(byKey[b].name))
        const featured = Array.from(groups.values()).filter(group => group.keys.length)
        catalogue.entries = { categories: obj.categories, byKey, alphabetical, featured }
      } catch (_) {
        catalogue.entries = null
        catalogue.problem = "Could not load the Dayridge catalogue."
      }
    }
  }
  onSizeChanged: images = ({})
  onBatchChanged: {
    if (entries) problem = ""
    if (batch) delay.restart()
    else delay.stop()
  }
  Timer {
    id: delay
    interval: 100
    onTriggered: {
      if (!catalogue.batch || pictures.running) return
      const keys = catalogue.requested.filter(k => !catalogue.images[k])
      if (!keys.length) return
      const args = ["timeout", "-k", "2", "45", catalogue.studio, "thumbnails", "--json", "--size", catalogue.size]
      for (const k of keys) args.push("--scene", catalogue.entries.byKey[k].id)
      pictures.batch = catalogue.batch
      pictures.pending = new Set(keys)
      pictures.command = args
      pictures.running = true
    }
  }
  function retry() {
    if (!entries) load()
    else { problem = ""; delay.restart() }
  }
  Process {
    id: pictures
    property string batch
    property var pending
    stdout: StdioCollector { id: result }
    onExited: (code, status) => {
      if (batch !== catalogue.batch) { if (catalogue.batch) delay.restart(); return }
      try {
        const obj = JSON.parse(result.text)
        if (status || (code !== 0 && code !== 4) || obj.version !== 1) throw Error()
        const next = Object.assign({}, catalogue.images)
        for (const row of obj.thumbnails) {
          const k = catalogue.key(row.id)
          if (row.path?.startsWith("/") && pending.delete(k))
            next[k] = "file://" + row.path.split("/").map(part => encodeURIComponent(part)).join("/")
        }
        catalogue.images = next
        if (pending.size) throw Error()
      } catch (_) { catalogue.problem = "Some thumbnails are unavailable." }
    }
  }
}

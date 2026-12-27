import QtQml
import "../PickerResults.js" as Results

PickerPlugin {
  id: wallpapers
  name: "Wallpapers"
  keyword: "wall"
  description: "Apply a wallpaper by filename or directory"
  icon: "gallery-horizontal-end"
  required property var lookup
  required property bool active
  property var catalog: null
  property var pending: null
  signal applyRequested(string url)
  onActiveChanged: if (!active) {
    const job = pending
    pending = null
    catalog = null
    if (job?.abort) job.abort()
  }

  function filter(text, respond) {
    const rows = Results.filterSnapshot(catalog, text, row => row.detail + "/" + row.name, 50)
    respond(rows, catalog.length ? "No matching wallpapers" : "No images in the wallpaper folder")
  }
  query: (text, respond) => {
    if (wallpapers.catalog) return wallpapers.filter(text, respond)
    // The scan belongs to this opening of wall:. Only its filter changes.
    if (wallpapers.pending) {
      wallpapers.pending.text = text
      wallpapers.pending.respond = respond
      return
    }
    const job = {text, respond}
    wallpapers.pending = job
    job.abort = wallpapers.lookup.request("", rows => {
      if (wallpapers.pending !== job) return
      wallpapers.pending = null
      if (!Array.isArray(rows)) return job.respond([], "Could not read the wallpaper folder. Check Wallpaper settings.", true)
      wallpapers.catalog = rows
      wallpapers.filter(job.text, job.respond)
    })
  }
  activate: row => wallpapers.applyRequested(row.thumbnail)
}

import QtQml
import QtCore

QtObject {
  id: wallpapers
  readonly property int apiVersion: 1
  property var host
  property string helper
  function requires(api) {
    helper = api.env("QS_WALLPAPER") || decodeURIComponent(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation).toString().slice(7))
      + "/quickshell/backend/target/release/qs-wallpaper"
    return api.env("QS_WALLPAPER") ? [helper] : [helper, api.env("HOME") + "/.local/bin/dayridge"]
  }
  property bool applying: false
  readonly property bool active: host?.prefix === "wall:"
  property var catalog: null
  property var pending: null

  function plugin(api) {
    host = api
    return {
      name: "Wallpapers", keyword: "wall",
      description: "Apply a wallpaper by filename or directory",
      icon: "gallery-horizontal-end",
      secondaryActions: (row, menu) => {
        const url = row.thumbnail
        if (url?.startsWith("file://")) {
          menu.add("Open containing folder", "open", url.slice(0, url.lastIndexOf("/") + 1), "hard-drive")
          if (menu.handlers.quickShare) menu.add("Quick Share", "quickShare", url, "send")
          menu.copy("Copy absolute path", decodeURIComponent(url.slice(7)))
          menu.copy("Copy filename", row.name)
          menu.add("Open image", "open", url, "gallery-horizontal-end")
        }
        menu.settings("Wallpaper settings", "wallpaper")
      },
      query: (text, respond) => wallpapers.search(text, respond),
      activate: row => wallpapers.apply(row.thumbnail)
    }
  }

  function apply(url) {
    if (applying) return host.notify("Already applying a wallpaper")
    applying = true
    host.run([helper, "choose", url, "--remember"], 60, ok => {
      applying = false
      if (!ok) host.notify("Could not apply wallpaper")
    })
  }
  onActiveChanged: if (!active) {
    const job = pending
    pending = null
    catalog = null
    if (job?.abort) job.abort()
  }

  function filter(text, respond) {
    const rows = host.filterSnapshot(catalog, text, row => row.detail + "/" + row.name, 50)
    respond(rows, catalog.length ? "No matching wallpapers" : "No images in the wallpaper folder")
  }
  function search(text, respond) {
    if (wallpapers.catalog) return wallpapers.filter(text, respond)
    // The scan belongs to this opening of wall:. Only its filter changes.
    if (wallpapers.pending) {
      wallpapers.pending.text = text
      wallpapers.pending.respond = respond
      return
    }
    const job = {text, respond}
    wallpapers.pending = job
    job.abort = host.run([helper, "catalog"], 15, (ok, output) => {
      if (wallpapers.pending !== job) return
      wallpapers.pending = null
      let rows
      if (ok) {
        try { rows = JSON.parse(output) } catch (_) {}
      }
      if (!Array.isArray(rows) || !rows.every(row => typeof row?.name === "string" && typeof row.thumbnail === "string"))
        return job.respond([], "Check the wallpaper folder in Wallpaper settings.", true)
      wallpapers.catalog = rows
      wallpapers.filter(job.text, job.respond)
    })
  }
}

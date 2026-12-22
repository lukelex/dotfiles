import QtQml

PickerPlugin {
  id: wallpapers
  name: "Wallpapers"
  keyword: "wall"
  description: "Apply a wallpaper by filename or directory"
  icon: "gallery-horizontal-end"
  required property var lookup
  required property bool active
  property var catalog: null
  signal applyRequested(string url)
  onActiveChanged: if (!active) catalog = null

  function filter(text, respond) {
    const words = text.trim().toLowerCase().split(/\s+/)
    const rows = []
    for (const row of catalog) {
      const path = (row.detail + "/" + row.name).toLowerCase()
      if (words.every(word => path.includes(word))) rows.push(row)
      if (rows.length === 50) break
    }
    respond(rows, catalog.length ? "No matching wallpapers" : "No images in the wallpaper folder")
  }
  query: (text, respond) => {
    if (wallpapers.catalog) return wallpapers.filter(text, respond)
    return wallpapers.lookup.request("", rows => {
      if (!Array.isArray(rows)) return respond([], "Could not read the wallpaper folder. Check Wallpaper settings.", true)
      wallpapers.catalog = rows
      wallpapers.filter(text, respond)
    })
  }
  activate: row => wallpapers.applyRequested(row.thumbnail)
}

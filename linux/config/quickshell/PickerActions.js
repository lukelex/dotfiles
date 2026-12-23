.pragma library

// Build only when opened. Keep the original row as the action target even
// when a different provider finishes a search while the menu is visible.
function menu(row, plugin, query) {
  const items = plugin ? [] : (row.actions || []).slice()
  function add(name, operation, value, symbol = "copy") {
    items.push({name, operation, value, symbol, detail: row.name})
  }
  function copy(label, value) {
    if (value) add(label, "copy", value)
  }
  if (!plugin || plugin.keyword !== "file") return items
  const url = row.url
  if (url?.startsWith("file://")) {
    add("Open containing folder", "open", row.parentUrl || url.slice(0, url.lastIndexOf("/") + 1), "hard-drive")
    add(row.directory ? "Copy folder" : "Copy file", "copyFile", url)
    copy("Copy absolute path", decodeURIComponent(url.slice(7)))
    copy("Copy filename", row.name)
    add("Open terminal here", "terminal", decodeURIComponent((row.directory ? url : row.parentUrl).slice(7)), "hard-drive")
    if (!row.directory) add("Open in Neovim", "edit", decodeURIComponent(url.slice(7)), "layout-list")
  }
  return items
}

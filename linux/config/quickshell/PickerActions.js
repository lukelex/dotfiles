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
  function settings(label, section) {
    add(label, "settings", section, "settings")
  }
  if (!plugin) {
    copy("Copy desktop ID", row.id)
    copy("Copy application name", row.name)
    return items
  }
  const key = plugin.keyword
  if (row.completion !== undefined) add("Continue with result", "complete", "", plugin.icon)
  switch (key) {
    case "display":
      if (row.trial) add("Review layout before applying", "review", "", "monitor")
      if (!row.settings) copy("Copy profile name", row.name)
      if (!row.settings) settings("Open Displays", "monitors")
      else copy("Copy display status", row.detail)
      break
    case "vpn":
      if (row.location) copy("Copy country", row.location.replace(/_/g, " "))
      if (!row.settings) settings("Open Network settings", "network")
      copy("Copy VPN status", row.detail)
      break
    case "clip":
      add(row.pinned ? "Unpin" : "Pin", "clipboard", row.pinned ? "unpin" : "pin")
      add("Delete from history", "clipboard", "delete", "x")
      add("Quick Share", "quickShare", row.key, "send")
      settings("Clipboard settings", "desktop")
      break
    case "file":
    case "wall": {
      const url = row.url || row.thumbnail
      if (url?.startsWith("file://")) {
        add("Open containing folder", "open", row.parentUrl || url.slice(0, url.lastIndexOf("/") + 1), "hard-drive")
        if (key === "file") add(row.directory ? "Copy folder" : "Copy file", "copyFile", url)
        if (!row.directory) add("Quick Share", "quickShare", url, "send")
        copy("Copy absolute path", decodeURIComponent(url.slice(7)))
        copy("Copy filename", row.name)
        if (key === "file") {
          add("Open terminal here", "terminal", decodeURIComponent((row.directory ? url : row.parentUrl).slice(7)), "hard-drive")
          if (!row.directory) add("Open in Neovim", "edit", decodeURIComponent(url.slice(7)), "layout-list")
        }
        if (key === "wall") add("Open image", "open", url, "gallery-horizontal-end")
      }
      if (key === "wall") settings("Wallpaper settings", "wallpaper")
      break
    }
    case "ai":
    case "ask":
      add("Open in OpenCode", "delivery", "tool", plugin.icon)
      add("Run in background", "delivery", "notify", "bell")
      copy("Copy question", row.value)
      break
    case "web":
      copy("Copy search URL", "https://duckduckgo.com/?q=" + encodeURIComponent(row.name))
      copy("Copy query", row.name)
      break
    case "zeal":
      copy("Copy symbol", row.name)
      copy("Copy scoped search", row.search !== row.name ? row.search : "")
      break
    case "emoji":
    case "unicode":
      copy("Copy character name", row.name)
      copy("Copy code points", Array.from(row.glyph).map(c => "U+" + c.codePointAt(0).toString(16).toUpperCase().padStart(4, "0")).join(" "))
      break
    case "set":
      copy("Copy setting key", row.key || row.section)
      if (row.key) settings("Open settings page", row.section)
      break
    case "session":
      settings("Power settings", "power")
      settings("Idle & locking settings", "idle")
      break
    case "rem":
    case "timer":
      if (!row.cancelId) add("Show active " + (key === "rem" ? "reminders" : "timers"), "query", "cancel", plugin.icon)
      copy("Copy schedule", row.name + " · " + row.detail)
      break
    case "define":
    case "tr":
    case "base64":
      copy("Copy input", query)
      if (!row.submitQuery) copy("Copy result with input", query + "\n" + row.name)
      break
    case "calc":
    case "fx":
    case "unit":
    case "tz":
      copy("Copy calculation", query + " = " + row.name)
      copy("Copy input", query)
      break
    default:
      copy("Copy name", row.name)
  }
  return items
}

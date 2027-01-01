import QtQml
import "../../quickshell/SettingsRegistry.js" as Search

QtObject {
  id: settings
  readonly property int apiVersion: 1
  property var host
  readonly property var window: host?.services.settings ?? null
  function plugin(api) {
    host = api
    return {
      name: "System Settings", keyword: "set", icon: "settings",
      globalSearch: true, matchesGlobal: text => text.length >= 3 && /[a-z]/i.test(text),
      description: "Open a settings page or individual control",
      available: Qt.binding(() => !!settings.window),
      query: (text, respond, prefix) => settings.search(text, respond, prefix),
      activate: row => {
        api.services.openSettings(api.screen, row.section)
        if (row.key) settings.window?.showSetting(row.section, row.key)
      },
      handlers: {settings: (section, screen) => api.services.openSettings(screen, section)},
      secondaryActions: (row, menu) => {
        menu.copy("Copy setting key", row.key || row.section)
        if (row.key) menu.settings("Open settings page", row.section)
      }
    }
  }
  readonly property var entries: {
    return window ? Search.prepare(window.sections, window.supportedFields, host.services.batteryAvailable,
      window.service?.applications ?? []) : []
  }

  function search(text, respond, prefix) {
    const window = settings.window
    if (!window) return respond([], "System Settings is unavailable", true)
    const pages = window.sections
    const entries = settings.entries
    // Reserve typo suggestions for dedicated settings searches.
    const matches = text.trim() ? Search.results(text, entries, !!prefix) : entries.slice(0, pages.length).map(entry => entry.result)
    respond(matches.map(hit => {
      const page = pages.find(item => item.key === (hit.section === "display" ? "monitors" : hit.section))
      const parts = hit.label.split(" · ")
      return {
        name: hit.key ? parts.slice(1).join(" · ") : hit.label,
        detail: hit.key ? parts[0] : page.group,
        confidence: hit.key?.startsWith("app:") ? "low" : "normal",
        symbol: page.icon, section: hit.section, key: hit.key
      }
    }), "No matching settings")
  }
}

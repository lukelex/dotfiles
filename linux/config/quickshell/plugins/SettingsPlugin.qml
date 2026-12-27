import QtQml
import "../SettingsRegistry.js" as Search

PickerPlugin {
  id: settings
  name: "System Settings"
  keyword: "set"
  globalSearch: true
  matchesGlobal: text => text.length >= 3 && /[a-z]/i.test(text)
  description: "Open a settings page or individual control"
  icon: "settings"
  required property var controller
  required property var targetScreen
  readonly property var entries: {
    const window = controller.systemSettings
    return window ? Search.prepare(window.sections, window.supportedFields, controller.batteryAvailable,
      window.service?.applications ?? []) : []
  }

  query: (text, respond, prefix) => {
    const window = settings.controller.systemSettings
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
  activate: row => {
    settings.controller.openSystemSettings(settings.targetScreen, row.section)
    if (row.key) settings.controller.systemSettings?.showSetting(row.section, row.key)
  }
}

import QtQml
import QtCore

QtObject {
  readonly property int apiVersion: 1
  readonly property string helper: decodeURIComponent(StandardPaths.writableLocation(StandardPaths.GenericConfigLocation).toString().slice(7))
    + "/quickshell/backend/target/release/qs-share"
  readonly property list<string> requires: [helper]
  function plugin(api) {
    const share = (mode, source) => {
      const command = [helper, mode, source]
      if (api.clipboardDirectory && (source === "history" || /^[a-f0-9]{64}$/.test(source)))
        command.unshift("env", "PICKBOLT_CLIPBOARD_DIR=" + api.clipboardDirectory)
      api.launch(command)
    }
    return {
      keyword: "share", name: "Share", icon: "send",
      description: "Upload clipboard items or files and copy a link",
      globalSearch: true,
      matchesGlobal: text => /^share(\s|$)/i.test(text),
      query: (text, respond) => {
        const filter = text.replace(/^share\b/i, "").trim().toLowerCase()
        respond([
          {name: "Share clipboard", key: "current", detail: "Current text, image or copied files", symbol: "copy"},
          {name: "Share files", key: "files", detail: "Choose one or more files", symbol: "hard-drive"},
          {name: "Share from history", key: "history", detail: "Choose a saved clipboard item", symbol: "copy"}
        ].filter(row => row.name.toLowerCase().includes(filter)), "No matching share options")
      },
      activate: row => share("share", row.key),
      handlers: {quickShare: value => share("quick", value)}
    }
  }
}

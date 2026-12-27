import QtQml

PickerPlugin {
  id: session
  name: "Session actions"
  keyword: "session"
  globalSearch: true
  matchesGlobal: text => text.length >= 3
  description: "Lock, suspend, reboot, shut down or log out"
  icon: "power"
  signal runRequested(string action)
  readonly property var actions: [
    {name: "Lock", action: "lock", symbol: "lock", detail: "Lock the screen", alias: "lockscreen"},
    {name: "Suspend", action: "suspend", symbol: "moon", detail: "Lock and sleep", alias: "sleep"},
    {name: "Reboot", action: "reboot", symbol: "refresh-cw", detail: "Restart the computer", alias: "restart", confirm: true},
    {name: "Shutdown", action: "shutdown", symbol: "power", detail: "Power off the computer", alias: "poweroff", confirm: true},
    {name: "Logout", action: "logout", symbol: "log-out", detail: "End this session", alias: "signout", confirm: true}
  ]
  query: (text, respond, prefix) => {
    const needle = text.toLowerCase().replace(/\s/g, "")
    const matches = session.actions.filter(row => {
      if (!prefix) return row.action.startsWith(needle) || row.alias.startsWith(needle)
      return [row.action, row.detail.toLowerCase().replace(/\s/g, ""), row.alias].some(word => word.includes(needle))
    })
    respond(matches.map(row => !prefix && (needle === row.action || needle === row.alias)
      ? Object.assign({}, row, {confidence: "high"}) : row), "No matching session actions")
  }
  activate: row => session.runRequested(row.action)
}

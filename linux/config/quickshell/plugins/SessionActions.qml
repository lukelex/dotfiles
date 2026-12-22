import QtQml

PickerPlugin {
  id: session
  name: "Session actions"
  keyword: "session"
  description: "Lock, suspend, reboot, shut down or log out"
  icon: "power"
  signal runRequested(string action)
  readonly property var actions: [
    {name: "Lock", action: "lock", symbol: "lock", detail: "Lock the screen"},
    {name: "Suspend", action: "suspend", symbol: "moon", detail: "Lock and sleep"},
    {name: "Reboot", action: "reboot", symbol: "refresh-cw", detail: "Restart the computer", confirm: true},
    {name: "Shutdown", action: "shutdown", symbol: "power", detail: "Power off the computer", confirm: true},
    {name: "Logout", action: "logout", symbol: "log-out", detail: "End this session", confirm: true}
  ]
  query: (text, respond) => {
    const needle = text.toLowerCase().replace(/\s/g, "")
    respond(session.actions.filter(row => (row.action + " " + row.detail.toLowerCase().replace(/\s/g, "")).includes(needle)),
      "No matching session actions")
  }
  activate: row => session.runRequested(row.action)
}

import QtQml
import "Alarms.js" as Alarms

PickerPlugin {
  id: alarm
  required property bool reminder
  required property var store
  keyword: reminder ? "rem" : "timer"
  name: reminder ? "Reminder" : "Timer"
  icon: reminder ? "bell" : "alarm-clock"
  description: reminder ? "Remind me in 2h or at 17:30" : "Start a countdown, e.g. 15m tea"
  query: (text, respond) => {
    if (!alarm.store.ready) return respond([], "Alarm storage is unavailable", true)
    const overview = !alarm.reminder && !text.trim()
    if (overview || /^cancel(?:\s|$)/i.test(text)) {
      const needle = text.slice(6).trim().toLowerCase()
      const active = alarm.store.pending.filter(item => item.kind === alarm.keyword && item.label.toLowerCase().includes(needle))
      return respond(active.map(item => ({
        name: "Cancel " + (item.label || alarm.name), detail: Alarms.when(item.due),
        symbol: alarm.icon, cancelId: item.id, timerDue: alarm.reminder ? null : item.due
      })), overview ? "No active timers · Try 15m tea" : "No matching " + (alarm.reminder ? "reminders" : "timers"))
    }
    const now = Date.now()
    const spec = Alarms.parse(text, alarm.reminder, now)
    if (spec?.error) return respond([], spec.error, true)
    if (!spec) return respond([], alarm.reminder
      ? "Try in 2h check build, at 17:30 call home, or cancel"
      : "Try 15m tea or type cancel to see active timers")
    respond([{
      name: spec.label || alarm.name, symbol: alarm.icon, spec,
      detail: (alarm.reminder ? "Remind me" : "Start timer") + " · " + (spec.due ? Alarms.when(spec.due) : spec.duration)
    }])
  }
  activate: row => {
    if (row.cancelId) alarm.store.cancel(row.cancelId)
    else alarm.store.schedule(alarm.keyword, row.spec)
  }
}

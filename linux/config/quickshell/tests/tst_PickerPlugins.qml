import QtQuick
import QtTest
import ".."
import "../plugins"
import "../SettingsRegistry.js" as Settings
import "../PickerResults.js" as Results
import "../plugins/Alarms.js" as Alarms

TestCase {
  id: test
  name: "PickerPlugins"
  property var actions: []
  property var senders: []
  function record(value) { actions.push(value) }
  function init() {
    registry.clear()
    actions = []
    senders = [{key: "chrome", appName: "Google Chrome"}]
  }
  QtObject {
    id: alarms
    property bool ready: true
    property var pending: [
      { id: 12, label: "Tea", due: 1800000000000, kind: "timer" },
      { id: 13, label: "Read", due: 1800000000001, kind: "rem" }
    ]
    function cancel(id) { test.record(id) }
    function schedule(kind, spec) { test.record([kind, spec.delay, spec.label]) }
  }
  QtObject {
    id: desktop
    property var systemSettings: desktop
    property var monitors: desktop
    property var vpnService: desktop
    property bool reading: false
    property bool refreshing: false
    property bool busy: false
    property bool dirty: false
    property bool pending: false
    property string error: ""
    property bool installed: true
    property bool statusKnown: true
    property bool connected: true
    property string statusText: "Connected"
    property string country: "Canada"
    property string statusError: ""
    property string locationsError: ""
    property var locationOptions: [{value:"",label:"Recommended"},{value:"United_Kingdom",label:"United Kingdom"}]
    property var snapshot: ({session:"x11", profiles:[
      {name:"Office",session:"x11",available:true,outputs:[]},
      {name:"Other",session:"wayland",available:true,outputs:[]}]})
    function prepareMonitors() {}
    function refresh() {}
    function refreshLocations() {}
    function activateProfile(name) { test.record(name) }
    function openSystemSettings(screen, section) { test.record(section) }
    function connectLocation(location) { test.record(location) }
    function startRequest(connect, location) { test.record(connect) }
  }
  PickerRegistry {
    id: registry
    DevicePlugin { displays: true; active: registry.prefix === "display:"; controller: desktop; targetScreen: null }
    DevicePlugin { displays: false; active: registry.prefix === "vpn:"; controller: desktop; targetScreen: null }
    Wallpapers {
      active: registry.prefix === "wall:"
      lookup: ({ request: (_, reply) => reply([
        {name: "Lake.png", detail: "Winter/Alps", thumbnail: "file:///Winter/Alps/Lake.png"},
        {name: "Lake.png", detail: "Summer", thumbnail: "file:///Summer/Lake.png"}
      ]) })
      onApplyRequested: url => test.record(url)
    }
    UnicodePicker {
      lookup: ({ request: (_, reply) => reply([{name: "RIGHTWARDS ARROW", glyph: "→"}]) })
      onCopyRequested: value => test.record(value)
    }
    SettingsPlugin {
      id: settingsPlugin
      targetScreen: "focused"
      controller: ({
        systemSettings: {
          sections: Settings.pages(false),
          service: { applications: test.senders },
          supportedFields: [{key: "display.nightTemperature", label: "Night temperature"}],
          showSetting: (section, key) => test.record([section, key])
        },
        openSystemSettings: (screen, section) => test.record([screen, section])
      })
    }
    Emoji {
      id: emoji
      property int requests: 0
      lookup: ({request: (_, reply) => {
        emoji.requests++
        reply([["🛸", "flying saucer", "space"], ["🚀", "rocket", "space launch"], ["🌌", "outer space", "stars"]])
      }})
      onCopyRequested: value => test.record(value)
    }
    WebSearch { onOpenRequested: url => test.record(url) }
    Documentation {
      id: docs
      property var finish
      property var requestArgs
      lookup: ({request: (args, reply) => {
        docs.requestArgs = args
        docs.finish = reply
      }})
      onSearchRequested: argument => test.record(argument)
    }
    Units { onCopyRequested: value => test.record(value) }
    Currency {
      id: fx
      property int requests: 0
      lookup: ({request: (_, reply) => {
        fx.requests++
        reply({date: "2026-01-12", rates: {EUR: 1, USD: 1.25, DKK: 7.5}})
      }})
      onCopyRequested: value => test.record(value)
    }
    TimeZones {
      lookup: ({request: (text, reply) => reply({ rows: [{name: "12:00 UTC", detail: text}] })})
      onCopyRequested: value => test.record(value)
    }
    AlarmPlugin { reminder: false; store: alarms }
    AlarmPlugin { reminder: true; store: alarms }
  }

  function choose(text) {
    registry.update(text)
    compare(actions.length, 0)
    verify(registry.rows.length > 0, registry.message)
    registry.plugin.activate(registry.rows[0])
  }
  function test_displays() {
    desktop.reading = true
    registry.update("display:")
    wait(5)
    compare(registry.rows.length, 0)
    desktop.reading = false
    tryVerify(() => registry.rows.length === 2)
    compare(actions.length, 0)
    registry.plugin.activate(registry.rows[0])
    compare(actions, ["monitors", "Office"])
    desktop.dirty = true
    registry.update("off")
    tryVerify(() => registry.rows.length === 1)
    registry.plugin.activate(registry.rows[0])
    compare(actions, ["monitors", "Office", "monitors"])
    desktop.dirty = false
  }
  function test_vpn() {
    registry.update("vpn: united")
    tryVerify(() => registry.rows.length === 1)
    compare(actions.length, 0)
    registry.plugin.activate(registry.rows[0])
    compare(actions, ["network", "United_Kingdom"])
    registry.update("disconnect")
    tryVerify(() => registry.rows.length === 1)
    registry.plugin.activate(registry.rows[0])
    compare(actions, ["network", "United_Kingdom", "network", false])
  }
  function test_globalProviders() {
    for (const [text, keyword] of [["180 cm to ft", "unit"], ["3pm London", "tz"],
                                 ["14:00 UTC to Tokyo", "tz"], ["bluetooth", "set"]]) {
      registry.update(text)
      verify(registry.globalResult.rows.some(row => row.provider.keyword === keyword), text)
      compare(registry.prefix, "")
    }
    registry.update("180 cm to kg")
    verify(!registry.failed)
    verify(!registry.globalResult.rows.some(row => row.provider.keyword === "unit"))
    registry.update("rocket")
    verify(!registry.globalResult.rows.some(row => ["emoji", "tz", "web"].includes(row.provider.keyword)))
    compare(actions.length, 0)
  }
  function test_wallpapers() {
    registry.update("wall: lake")
    compare(registry.rows.length, 2)
    choose("alps LAKE")
    compare(actions, ["file:///Winter/Alps/Lake.png"])
  }
  Component {
    id: delayedWallpapers
    PickerRegistry {
      id: search
      property var replies: []
      property int cancellations: 0
      Wallpapers {
        active: search.prefix === "wall:"
        lookup: ({request: (_, reply) => {
          search.replies.push(reply)
          return () => { ++search.cancellations }
        }})
      }
    }
  }
  function test_wallpaperScanPerOpening() {
    const search = createTemporaryObject(delayedWallpapers, test)
    search.update("wall:")
    search.update("lake")
    search.update("summer LAKE")
    compare(search.replies.length, 1)
    compare(search.cancellations, 0)
    search.replies[0]([{name: "Lake.png", detail: "Winter"}, {name: "Lake.png", detail: "Summer"}])
    compare(search.rows.length, 1)
    compare(search.rows[0].detail, "Summer")
    search.update("")
    compare(search.rows.length, 2)
    search.clear()
    search.update("wall:")
    search.clear()
    compare(search.cancellations, 1)
    search.update("wall:")
    search.replies[1]([{name: "Stale.png", detail: "Winter"}])
    compare(search.rows.length, 0)
    search.replies[2](null)
    verify(search.failed)
    search.update("lake")
    search.replies[3]([{name: "Lake.png", detail: "Alps"}])
    compare(search.rows[0].detail, "Alps")
  }
  function test_unicode() {
    choose("unicode: U+2192")
    compare(actions, ["→"])
  }
  function test_settings() {
    registry.update("Chr")
    const app = {name: "Google Chrome", title: "google chrome"}
    const matches = Results.merge([app], registry.globalResult.rows, "Chr")
    compare(matches[0], app)
    verify(matches.some(row => row.key === "app:chrome"))
    registry.update("set: lock screen")
    verify(!registry.rows.some(row => row.section === "lockScreen"))
    choose("night light")
    compare(actions, [["focused", "display"], ["display", "display.nightTemperature"]])
  }
  function test_settingsIndexTracksSenders() {
    const entries = settingsPlugin.entries
    registry.update("set: chrome")
    compare(registry.rows[0].key, "app:chrome")
    verify(settingsPlugin.entries === entries)
    senders = [{key: "firefox", appName: "Firefox"}]
    registry.update("firefox")
    compare(registry.rows[0].key, "app:firefox")
    registry.update("chrome")
    compare(registry.rows.length, 0)
  }
  function test_emoji() {
    choose("emoji: space launch")
    compare(actions, ["🚀"])
    registry.update("SPACE")
    compare(registry.rows.map(row => row.glyph), ["🌌", "🛸", "🚀"])
    registry.update("flying_saucer")
    compare(registry.rows[0].glyph, "🛸")
    registry.clear()
    registry.update("emoji: 🚀")
    compare(registry.rows[0].name, "rocket")
    compare(emoji.requests, 1)
  }
  function test_web() {
    choose("web: C++ & 日本")
    compare(actions, ["https://duckduckgo.com/?q=C%2B%2B%20%26%20%E6%97%A5%E6%9C%AC"])
  }
  function test_docsets() {
    verify(!registry.routes.has("ruby:"))
    docs.docsets = ["ruby", "web"]
    compare(registry.routes.get("web:").name, "Web search")
    registry.update(":rub")
    compare(registry.rows[0].completion, "ruby: ")
    compare(registry.update("Ruby: Array"), "Array")
    compare(docs.requestArgs, ["ruby", "Array"])
    compare(registry.rows.length, 1)
    compare(registry.rows[0].search, "ruby:Array")
    docs.finish(["Array", "Array.[]="])
    compare(registry.rows.length, 2)
    const choice = registry.rows[1]
    registry.clear()
    compare(actions.length, 0)
    docs.activate(choice)
    compare(actions, ["ruby%3AArray.%5B%5D%3D"])
    docs.docsets = []
    registry.update(":rub")
    compare(registry.rows.length, 0)
  }
  function test_javascriptAlias() {
    verify(!registry.routes.has("js:"))
    docs.docsets = ["javascript"]
    compare(registry.routes.get("js:"), registry.routes.get("javascript:"))
    registry.update("js: arr map")
    compare(docs.requestArgs, ["javascript", "arr map"])
    compare(registry.rows[0].search, "javascript:arr map")
    docs.finish(["Array.prototype.map"])
    docs.activate(registry.rows[1])
    compare(actions, ["javascript%3AArray.prototype.map"])
    docs.docsets = []
  }
  function test_zeal() {
    choose("zeal: 100% & #")
    compare(actions, ["100%25%20%26%20%23"])
  }
  function test_units() {
    choose("unit: 32 F to C")
    compare(actions, ["0 °C"])
    compare(registry.rows[0].completion, "0 °C to ")
  }
  function test_currency() {
    registry.update("10 USD to")
    compare(fx.requests, 0)
    registry.update("10 USD to DKK")
    const result = registry.globalResult.rows.find(row => row.provider === fx)
    verify(result)
    compare(result.name, "60 DKK")
    compare(fx.requests, 1)
    registry.update("fx: 10 USD to")
    choose("10.5 usd to DKK")
    compare(actions, ["63 DKK"])
    verify(registry.rows[0].detail.includes("2026-01-12"))
    compare(registry.rows[0].completion, "63 DKK to ")
    registry.update("USD in EUR")
    compare(registry.rows[0].name, "0.8 EUR")
    registry.update("USD to ZZZ")
    verify(registry.failed)
    compare(fx.requests, 1)
  }
  function test_zones() {
    choose("tz: london")
    compare(actions, ["12:00 UTC"])
    compare(registry.rows[0].detail, "london")
  }
  function test_reminder() {
    choose("rem: in 2h check build")
    compare(actions, [["rem", 7200000, "check build"]])
  }
  function test_timer() {
    choose("timer: 15m tea")
    compare(actions, [["timer", 900000, "tea"]])
  }
  function test_timerNotifications() {
    compare(Alarms.timerLabel("Tea", 900000), "Tea (15 minutes)")
    compare(Alarms.timerLabel("", 5400000), "1 hour 30 minutes")
    compare(Alarms.timerLabel("Stretch", 1000), "Stretch (1 second)")
    compare(Alarms.timerLabel("Legacy", 0), "Legacy")
  }
  function test_timerOverview() {
    registry.update("timer:")
    compare(registry.rows.length, 1)
    const row = registry.rows[0]
    compare(row.name, "Cancel Tea")
    compare(row.cancelId, 12)
    compare(Alarms.remaining(row.timerDue, 1800000000000 - 3661000), "1:01:01")
    compare(Alarms.remaining(row.timerDue, 1800000000000 - 1), "00:01")
    compare(actions, [])
    registry.update("5m")
    compare(registry.rows[0].spec.delay, 300000)
    registry.update("")
    compare(registry.rows[0].cancelId, 12)
  }
  function test_cancel() {
    choose("timer: cancel")
    compare(registry.rows.length, 1)
    compare(actions, [12])
  }
}

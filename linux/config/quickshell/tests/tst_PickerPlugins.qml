import QtQuick
import QtTest
import ".."
import "../plugins"
import "../SettingsRegistry.js" as Settings

TestCase {
  id: test
  name: "PickerPlugins"
  property var actions: []
  function record(value) { actions.push(value) }
  function init() {
    registry.clear()
    actions = []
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
  PickerRegistry {
    id: registry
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
      targetScreen: "focused"
      controller: ({
        systemSettings: {
          sections: Settings.pages(false),
          supportedFields: [{key: "display.nightTemperature", label: "Night temperature"}],
          showSetting: (section, key) => test.record([section, key])
        },
        openSystemSettings: (screen, section) => test.record([screen, section])
      })
    }
    Emoji {
      lookup: ({request: (_, reply) => reply([["🛸", "flying saucer", "space"], ["🚀", "rocket", "space launch"]])})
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
  function test_wallpapers() {
    registry.update("wall: lake")
    compare(registry.rows.length, 2)
    choose("alps LAKE")
    compare(actions, ["file:///Winter/Alps/Lake.png"])
  }
  function test_unicode() {
    choose("unicode: U+2192")
    compare(actions, ["→"])
  }
  function test_settings() {
    registry.update("set: lock screen")
    verify(!registry.rows.some(row => row.section === "lockScreen"))
    choose("night light")
    compare(actions, [["focused", "display"], ["display", "display.nightTemperature"]])
  }
  function test_emoji() {
    choose("emoji: space launch")
    compare(actions, ["🚀"])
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
    const result = registry.globalRows.find(row => row.provider === fx)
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
  function test_cancel() {
    choose("timer: cancel")
    compare(registry.rows.length, 1)
    compare(actions, [12])
  }
}

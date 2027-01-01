import QtQuick
import QtTest
import "../../pickbolt/plugins" as Desktop
import "../SettingsRegistry.js" as Search

TestCase {
  id: test
  name: "PickboltDesktop"
  property var actions: []
  property var rows: []
  property var replies: []
  property int cancelled: 0
  property string prefix: ""
  readonly property var services: desktop
  readonly property string screen: "focused"
  function env(key) { return key === "HOME" ? "/home/test" : "" }
  function launch(argv) { actions.push(argv) }
  function run(argv, seconds, reply) {
    if (argv[1] === "choose") {
      actions.push(argv.slice(1))
      reply(true, "")
      return
    }
    replies.push(reply)
    return () => { ++cancelled }
  }
  function filterSnapshot(items, text, terms, limit) {
    const words = text.toLowerCase().split(/\s+/)
    return items.filter(row => words.every(word => terms(row).toLowerCase().includes(word))).slice(0, limit)
  }
  function query(provider, text) {
    rows = []
    prefix = provider.keyword + ":"
    provider.query(text, result => { rows = result }, prefix)
  }
  function init() {
    actions = []
    replies = []
    cancelled = 0
    desktop.service = {applications: [{key: "chrome", appName: "Google Chrome"}]}
  }
  function cleanup() { prefix = "" }

  QtObject {
    id: desktop
    readonly property var settings: desktop
    readonly property var monitors: desktop
    readonly property var vpn: desktop
    readonly property bool batteryAvailable: false
    readonly property var sections: Search.pages(false)
    readonly property var supportedFields: [{key: "display.nightTemperature", label: "Night temperature"}]
    property var service: ({applications: []})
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
    property var locationOptions: [{value:"",label:"Recommended"},{value:"United_Kingdom",label:"United Kingdom"}]
    property var snapshot: ({session:"x11", profiles:[
      {name:"Office",session:"x11",available:true,outputs:[]},
      {name:"Other",session:"wayland",available:true,outputs:[]}]})
    function prepareMonitors() {}
    function refresh() {}
    function refreshLocations() {}
    function activateProfile(name) { test.actions.push(name) }
    function openSettings(target, section) { test.actions.push([target, section]) }
    function showSetting(section, key) { test.actions.push([section, key]) }
    function connectLocation(location) { test.actions.push(location) }
    function startRequest(connect, location) { test.actions.push(connect) }
  }
  Desktop.Displays { id: displays }
  Desktop.Vpn { id: vpn }
  Desktop.Settings { id: settingsPlugin }
  Desktop.Wallpapers { id: wallpapers }

  function test_displays() {
    const provider = displays.plugin(test)
    desktop.reading = true
    query(provider, "")
    wait(5)
    compare(rows.length, 0)
    desktop.reading = false
    tryVerify(() => rows.length === 2)
    compare(actions.length, 0)
    provider.activate(rows[0])
    compare(actions, [["focused", "monitors"], "Office"])
    desktop.dirty = true
    query(provider, "off")
    tryVerify(() => rows.length === 1)
    provider.activate(rows[0])
    compare(actions, [["focused", "monitors"], "Office", ["focused", "monitors"]])
    desktop.dirty = false
  }
  function test_vpn() {
    const provider = vpn.plugin(test)
    query(provider, "united")
    tryVerify(() => rows.length === 1)
    compare(actions.length, 0)
    provider.activate(rows[0])
    query(provider, "disconnect")
    tryVerify(() => rows.length === 1)
    provider.activate(rows[0])
    compare(actions, [["focused", "network"], "United_Kingdom", ["focused", "network"], false])
  }
  function test_settings() {
    const provider = settingsPlugin.plugin(test)
    provider.query("bluetooth", results => { rows = results }, "")
    verify(rows.length > 0)
    query(provider, "lock screen")
    verify(!rows.some(row => row.section === "lockScreen"))
    query(provider, "night light")
    provider.activate(rows[0])
    compare(actions, [["focused", "display"], ["display", "display.nightTemperature"]])
    const entries = settingsPlugin.entries
    query(provider, "chrome")
    compare(rows[0].key, "app:chrome")
    verify(settingsPlugin.entries === entries)
    desktop.service = {applications: [{key: "firefox", appName: "Firefox"}]}
    query(provider, "firefox")
    compare(rows[0].key, "app:firefox")
    query(provider, "chrome")
    compare(rows.length, 0)
  }
  function test_wallpapers() {
    compare(wallpapers.requires(test)[1], "/home/test/.local/bin/dayridge")
    compare(wallpapers.requires({env: () => "/custom"}), ["/custom"])
    const provider = wallpapers.plugin(test)
    query(provider, "")
    query(provider, "summer LAKE")
    compare(replies.length, 1)
    const catalog = JSON.stringify(["Winter", "Summer"].map(detail =>
      ({name: "Lake.png", detail, thumbnail: "file:///" + detail + "/Lake.png"})))
    replies[0](true, catalog)
    compare(rows.length, 1)
    compare(rows[0].detail, "Summer")
    provider.activate(rows[0])
    compare(actions, [["choose", "file:///Summer/Lake.png", "--remember"]])
    query(provider, "")
    compare(rows.length, 2)
    prefix = ""
    query(provider, "")
    prefix = ""
    compare(cancelled, 1)
    query(provider, "")
    replies[1](true, catalog)
    compare(rows.length, 0)
    replies[2](false, "")
    query(provider, "lake")
    replies[3](true, catalog)
    compare(rows.length, 2)
  }
}

pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Io

Item {
  id: playback
  required property var browser
  readonly property bool allowed: browser.active && !browser.library.reduceMotion && !browser.library.onBattery
  readonly property bool busy: render.running
  property bool playing: false
  property int hour: 0
  property int shown: -1
  property string original: ""
  property string source: ""
  property string frame: ""
  readonly property bool current: allowed && browser.request === original && browser.scene === source
  onCurrentChanged: if (!current) stop()
  function stop() {
    playing = false
    frame = ""
    shown = -1
  }
  function start() {
    if (!allowed || busy || !browser.request || !browser.selectedFrame || browser.request !== browser.loaded) return
    original = browser.request
    source = browser.scene
    hour = 0
    playing = true
    next()
  }
  function next() {
    if (!playing || !current || busy) return
    if (hour === 24) { stop(); return }
    const data = JSON.parse(original)
    const instant = new Date(data.time)
    instant.setHours(hour, 0, 0, 0)
    data.time = instant.getTime()
    data.source = source
    data.displays = [{name: "QS-PREVIEW", width: 512, height: 288}]
    render.command = browser.command("daylightInspect", JSON.stringify(data))
    render.running = true
  }
  // One pass, one outstanding frame, no callbacks outside playback.
  Timer {
    running: playback.playing
    interval: 833
    repeat: true
    onTriggered: playback.next()
  }
  Process {
    id: render
    stdout: StdioCollector { id: output }
    onExited: (code, status) => {
      if (!playback.playing || !playback.current) return
      const url = output.text.trim()
      if (code || status || !url.startsWith("file:///")) {
        playback.stop()
        playback.browser.problem = "Day preview unavailable. Try again."
        return
      }
      // The renderer reuses one bounded inspection file.
      playback.frame = ""
      playback.frame = url
      playback.shown = playback.hour++
    }
  }
}

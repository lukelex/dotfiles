pragma ComponentBehavior: Bound

import QtQml

QtObject {
  id: channel
  required property var backend
  required property string module
  required property bool active
  readonly property bool enabled: backend?.enabled ?? false
  readonly property bool wanted: enabled && active && backend.ready
  property int generation: 0
  property bool stopping: false
  signal received(var payload)
  signal interrupted()
  signal started()

  function start() {
    if (!wanted || generation || stopping) return
    generation = ++backend.serial
    if (!backend.send(module, generation, "start")) reset(true)
    else started()
  }

  function stop() {
    retry.stop()
    if (!generation || stopping) return
    stopping = true
    if (!backend?.send(module, generation, "stop")) reset(false)
  }

  function request(data) {
    return wanted && generation > 0 && !stopping && backend.send(module, generation, "request", data)
  }

  function reset(failed) {
    generation = 0
    stopping = false
    if (failed) interrupted()
    if (wanted) {
      if (failed) retry.restart()
      else Qt.callLater(channel.start)
    }
  }

  function accept(message) {
    if (!generation || message.module !== module || message.generation !== generation) return
    if (message.event === "stopped" || message.event === "failed") {
      reset(!stopping)
    } else if (message.event === "rejected") {
      reset(true)
    } else if (wanted && !stopping && message.event === "data") {
      received(message.data)
    }
  }

  readonly property Timer retry: Timer { interval: 1500; onTriggered: channel.start() }
  readonly property Connections connection: Connections {
    target: channel.enabled ? channel.backend : null
    function onFrame(message) { channel.accept(message) }
    function onReadyChanged() {
      if (!channel.backend.ready && channel.generation) channel.reset(true)
    }
  }
  onWantedChanged: {
    if (wanted) Qt.callLater(channel.start)
    else if (backend?.ready) stop()
  }
  Component.onCompleted: start()
  Component.onDestruction: stop()
}

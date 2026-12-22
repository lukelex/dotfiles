pragma ComponentBehavior: Bound

import QtQuick
import QtCore
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import "BluetoothFallback.js" as Fallback

QtObject {
  id: fallback
  required property var service
  readonly property Settings local: Settings {
    id: store
    location: "file://" + (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
      + "/dotfiles/bluetooth-audio.conf"
    property string actions: "{}"
  }
  readonly property var policies: Fallback.policies(store.actions)
  readonly property var sink: service.audio?.defaultAudioSink ?? null
  readonly property string selected: sink?.name || ""
  property var history: ({ current: "", before: "", earlier: "", at: 0 })
  onSelectedChanged: history = Fallback.changed(history, selected, Date.now())
  readonly property var sinks: Pipewire.nodes.values.filter(node => node.type === PwNodeType.AudioSink)
  readonly property var connected: service.connectedBluetoothDevices.map(device => device.address)
  property var previous: []
  property string muteAddress: ""
  readonly property bool canMute: !!muteAddress && !!sink?.ready && !!sink.audio
    && !Fallback.owns(muteAddress, selected)
  onCanMuteChanged: {
    if (!canMute) return
    sink.audio.muted = true
    muteAddress = ""
    expiry.stop()
  }
  readonly property Timer expiry: Timer {
    interval: 2500
    onTriggered: fallback.muteAddress = ""
  }
  onConnectedChanged: {
    const removed = previous.filter(address => address && !connected.includes(address))
    const last = previous
    previous = connected
    if (connected.includes(muteAddress)) muteAddress = ""
    for (const address of removed) {
      if (last.filter(item => item === address).length !== 1) continue
      const plan = Fallback.plan(policies[address], address, history, sinks.map(node => node.name), Date.now())
      if (!plan) continue
      if (plan.action === "pause") {
        const players = Mpris.players.values.filter(player => player.ready && player.canControl && player.isPlaying && player.canPause)
        for (const player of players) player.pause()
      } else if (plan.action === "mute") {
        expiry.restart()
        muteAddress = address
      } else {
        const target = sinks.find(node => node.name === plan.name)
        if (target && !service.audio?.busy) Pipewire.preferredDefaultAudioSink = target
      }
    }
  }

  function options(address) {
    const entries = [
      { label: "Follow system default", action: "system" },
      { label: "Pause playing media", action: "pause" },
      { label: "Mute the next output", action: "mute" },
      { label: "Restore previous output", action: "previous" }
    ]
    for (const node of sinks) {
      if (node.name && !Fallback.owns(address, node.name) && sinks.filter(item => item.name === node.name).length === 1)
        entries.push({ label: "Switch to " + (node.description || node.name), action: "output", name: node.name })
    }
    const saved = policies[address]
    if (saved?.action === "output" && !entries.some(entry => entry.name === saved.name))
      entries.push({ label: "Saved output unavailable", action: "output", name: saved.name })
    return entries
  }
  function save(address, entry) {
    if (!address || !entry) return
    const updated = Object.assign({}, policies)
    if (entry.action === "system") delete updated[address]
    else updated[address] = { action: entry.action, name: entry.name }
    store.actions = JSON.stringify(updated)
    store.sync()
  }
}

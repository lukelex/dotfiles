pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.I3

Scope {
  id: root
  required property var controller
  readonly property bool hyprlandSession: controller.hyprlandSession
  property bool resizeMode: false
  property int resizeModeRevision: 0
  property string i3Layout: ""
  property string i3LayoutFocusId: ""
  property int i3LayoutRevision: 0
  readonly property BackendProbe layoutProbe: BackendProbe {
    backend: root.controller.preferences.backend
    module: "i3-layout"
    active: !root.hyprlandSession
    onSampled: (text, code) => {
      if (code === 0) root.applyI3Layout(text, root.i3LayoutRevision)
      else if (!i3LayoutQuery.running) {
        i3LayoutQuery.revision = root.i3LayoutRevision
        i3LayoutQuery.running = true
      }
    }
  }
  readonly property BackendProbe modeProbe: BackendProbe {
    id: nativeMode
    property int revision: -1
    backend: root.controller.preferences.backend
    module: "i3-mode"
    active: revision >= 0 && !root.hyprlandSession
    onSampled: (text, code) => {
      if (code === 0) root.applyI3BindingState(text, revision)
      else if (!i3BindingState.running) {
        i3BindingState.revision = revision
        i3BindingState.running = true
      }
      revision = -1
    }
  }
  readonly property string currentLayoutName: i3Layout
  readonly property string focusedMonitorName: I3.focusedMonitor?.name ?? ""
  readonly property int focusedWorkspaceNumber: I3.workspaces.values.find(workspace => workspace.focused)?.number ?? 0

  function workspaceFor(number) {
    return I3.workspaces.values.find(workspace => workspace.number === number) ?? null
  }
  function activateWorkspace(number, workspace) {
    if (workspace) workspace.activate()
    else if (number > 0) I3.dispatch("workspace " + number)
  }
  function isOccupied(workspace) {
    const tree = workspace.lastIpcObject
    return !!(tree?.nodes?.length || tree?.floating_nodes?.length)
  }
  function workspaceAppId(workspace) {
    let node = workspace.lastIpcObject
    // i3 records focus order at each split, including floating containers.
    while (node && !node.window_properties) {
      const children = [...(node.nodes ?? []), ...(node.floating_nodes ?? [])]
      node = children.find(child => child.id === node.focus?.[0]) ?? children[0]
    }
    return node?.window_properties?.class || node?.window_properties?.instance || ""
  }
  function refreshLayout() { root.refreshI3Layout() }

  Connections {
    target: I3
    function onConnected() {
      if (!root.hyprlandSession)
        I3.refreshWorkspaces()
      root.refreshI3Layout()
    }
    function onRawEvent(event) {
      if (root.hyprlandSession || !event)
        return
      if (event.type === "workspace")
        root.refreshI3Layout()
    }
  }

  // I3.rawEvent only receives workspace/output events; the mode and binding
  // subscriptions need their own listener.
  I3IpcListener {
    subscriptions: root.hyprlandSession ? [] : ["mode", "binding", "window"]
    onIpcEvent: event => {
      if (event.type === "window") {
        try {
          if (["focus", "move", "floating", "close"].includes(JSON.parse(event.data).change))
            focusRefresh.start()
        } catch (error) {
          console.warn("Invalid i3 window event:", error)
        }
        return
      }
      root.handleI3ModeEvent(event)
      root.handleI3BindingEvent(event)
    }
  }

  function handleI3ModeEvent(event) {
    if (root.hyprlandSession)
      return
    if (event.type === "subscribe") {
      // Query only after subscribing; newer mode events take precedence over the result.
      if (root.modeProbe?.enabled) {
        nativeMode.revision = root.resizeModeRevision
        nativeMode.refresh()
      } else if (!i3BindingState.running) {
        i3BindingState.revision = root.resizeModeRevision
        i3BindingState.running = true
      }
    } else if (event.type === "mode") {
      try {
        const mode = JSON.parse(event.data).change
        if (typeof mode === "string") {
          root.resizeModeRevision++
          root.resizeMode = mode === "resize"
        }
      } catch (error) {
        console.warn("Invalid i3 mode event:", error)
      }
    }
  }

  // Predict only certain outcomes; always confirm layout commands with i3.
  function handleI3BindingEvent(event) {
    if (root.hyprlandSession || !event || event.type !== "binding")
      return
    try {
      const payload = JSON.parse(event.data)
      if (payload.change !== "run")
        return
      const command = payload.binding && payload.binding.command
      if (typeof command !== "string")
        return
      const predicted = root.layoutFromBindingCommand(command)
      if (predicted)
        root.controller.maybeShowLayoutOsd(predicted)
      if (/^(layout|split)\s/.test(command.trim()))
        root.refreshI3Layout()
    } catch (error) {
      console.warn("Invalid i3 binding event:", error)
    }
  }

  function layoutFromBindingCommand(command) {
    const cmd = String(command || "").trim()
    if (cmd === "layout stacking" || cmd.startsWith("layout stacking,"))
      return "stacked"
    if (cmd === "layout tabbed" || cmd.startsWith("layout tabbed,"))
      return "tabbed"
    // Toggle-split only has a certain outcome when the current layout is a split.
    if ((cmd === "layout toggle split" || cmd === "split toggle"
         || cmd.startsWith("layout toggle split,") || cmd.startsWith("split toggle,"))
        && (root.i3Layout === "splith" || root.i3Layout === "splitv"))
      return root.i3Layout === "splitv" ? "splith" : "splitv"
    return ""
  }

  function applyI3BindingState(data, revision) {
    if (root.hyprlandSession || revision !== root.resizeModeRevision)
      return
    try {
      const mode = JSON.parse(data).name
      if (typeof mode === "string")
        root.resizeMode = mode === "resize"
    } catch (error) {
      console.warn("Invalid i3 binding state:", error)
    }
  }

  StatusProbe {
    id: i3BindingState

    property int revision: 0
    probeCommand: ["i3-msg", "-t", "get_binding_state"]
    onSampled: text => {
      if (text) root.applyI3BindingState(text, i3BindingState.revision)
    }
  }

  function refreshI3Layout() {
    if (root.hyprlandSession)
      return
    if (root.layoutProbe?.enabled && root.layoutProbe.wanted) {
      root.i3LayoutRevision++
      root.layoutProbe.refresh()
      return
    }
    if (i3LayoutQuery.running) {
      i3LayoutQuery.refreshPending = true
      return
    }
    root.i3LayoutRevision++
    i3LayoutQuery.revision = root.i3LayoutRevision
    i3LayoutQuery.running = true
  }

  function applyI3Layout(data, revision) {
    if (root.hyprlandSession || revision !== root.i3LayoutRevision)
      return
    try {
      const tree = JSON.parse(data)
      const compact = typeof tree.id === "string" && typeof tree.layout === "string"
      const focused = compact ? null : root.i3FocusedNode(tree, null)
      const layout = compact ? tree.layout : root.i3LayoutForFocus(focused)
      const focusId = compact ? tree.id : focused && focused.node.id !== undefined ? String(focused.node.id) : ""
      const focusChanged = focusId !== root.i3LayoutFocusId
      const layoutChanged = layout !== root.i3Layout
      root.i3Layout = layout
      root.i3LayoutFocusId = focusId
      // The poll also picks up incidental layout differences when focus moves
      // between windows, containers, or workspaces; only emit the OSD when the
      // focused node is unchanged, i.e. an active layout command ran.
      if (layoutChanged && !focusChanged)
        root.controller.maybeShowLayoutOsd(layout)
      else
        root.controller.armLayoutOsd(layout)
    } catch (error) {
      console.warn("Invalid i3 layout tree:", error)
    }
  }

  function i3FocusedNode(node, parent) {
    if (node.focused)
      return { node, parent }
    for (const child of node.nodes || []) {
      const found = root.i3FocusedNode(child, node)
      if (found)
        return found
    }
    return null
  }

  function i3LayoutForFocus(focused) {
    if (!focused)
      return ""
    // i3 applies layout to the container holding the focused one; an empty
    // focused workspace is itself the container.
    const container = focused.node.type === "workspace" ? focused.node : focused.parent
    return container && container.layout ? container.layout : ""
  }

  StatusProbe {
    id: i3LayoutQuery

    property int revision: 0
    property bool refreshPending: false
    probeCommand: ["i3-msg", "-t", "get_tree"]
    onSampled: text => {
      if (refreshPending) {
        refreshPending = false
        focusRefresh.start()
      } else if (text)
        root.applyI3Layout(text, i3LayoutQuery.revision)
    }
  }

  Timer {
    id: focusRefresh
    interval: 50
    onTriggered: root.refreshI3Layout()
  }

  // External IPC commands can change layout without any corresponding event.
  Timer {
    id: i3LayoutPoll
    interval: 10000
    repeat: true
    running: !root.hyprlandSession
    onTriggered: root.refreshI3Layout()
  }

  Component.onCompleted: root.refreshLayout()
}

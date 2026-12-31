pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls.Basic as Controls
import "ApplicationSearch.js" as Search
import "PickerResults.js" as Results
import "PickerActions.js" as Actions
import "plugins/Alarms.js" as Alarms
import "DesignTokens.js" as Design

FocusScope {
  id: picker
  required property var controller
  required property var iconPath
  required property bool reducedMotion
  required property PickerRegistry registry
  property var apps: []
  property string error: ""
  property var answer: null
  property var questions: []
  property var recall: null
  onQuestionsChanged: recall = null

  function recallQuestion(step) {
    if (!recall) {
      if (step < 0) return
      // A displayed answer's input is the last submission, not a search filter.
      const filter = answer ? "" : input.text.trim().toLowerCase()
      const matches = questions.filter(item => item.question.toLowerCase().startsWith(filter)
        && !(item.question === input.text && item.prefix === registry.prefix))
      if (!matches.length) return
      recall = { matches, index: -1, draft: { question: input.text, prefix: registry.prefix } }
    }
    const next = recall.index + step
    if (next >= recall.matches.length) return
    const item = next < 0 ? recall.draft : recall.matches[next]
    recall.index = next
    if (next < 0) recall = null
    detachAnswer()
    input.consumingPrefix = true
    registry.clear()
    registry.update(item.prefix + item.question)
    input.text = item.question
    input.cursorPosition = input.length
    input.consumingPrefix = false
    reset()
  }
  function detachAnswer() {
    const job = answer
    answer = null
    if (job) job.detach()
  }
  property int selected: 0
  // One display clock for all visible countdowns; expiry belongs to PickerAlarms.
  Timer {
    id: countdown
    property double now: 0
    running: picker.visible && picker.registry.prefix === "timer:" && !!picker.choices[0]?.timerDue
    interval: 1000
    repeat: true
    triggeredOnStart: true
    onTriggered: now = Date.now()
  }
  // The default Enter target is not a request to show its name.
  property int shelfHintIndex: -1
  property var actionApp: null
  property var confirmation: null
  property var selectedTarget: null
  readonly property bool searching: !!registry.plugin || input.text.trim() !== ""
  // The shelf can become visible before the previous search has been cleared.
  readonly property var shelfApps: Search.results(apps, "")
  readonly property var matches: {
    if (registry.prefix) return registry.rows
    const {text, rows} = registry.globalResult
    return text ? Results.merge(Search.results(apps, text), rows, text) : shelfApps
  }
  readonly property var choices: confirmation ? [confirmation] : actionApp?.actions ?? matches
  readonly property var current: choices[selected] ?? null
  readonly property bool expanded: searching || !!actionApp || !!error
  readonly property int header: Design.panel.headerHeight + 2 * Design.panel.padding
  readonly property int rowHeight: 46
  readonly property int footerHeight: 32
  readonly property int shelfHeight: 80
  readonly property bool hasShelf: shelfApps.length > 0
  function heightForRows(count) {
    return footerHeight + Math.min(6, Math.max(1, count)) * rowHeight
  }
  readonly property real resultsHeight: heightForRows(answer ? 6 : error ? 1 : choices.length)
  readonly property real shelfWidth: Math.min(width - 24, Math.max(128, shelfApps.length * 64 + 32))
  signal launch(var choice)
  signal secondary(string operation, string value)
  signal dismiss()

  implicitWidth: 520
  implicitHeight: header + heightForRows(6) + Design.panel.padding

  function prepare(catalog) {
    // Settle the shelf before exposing the first frame. In particular, a
    // previous search must not animate back to the shelf on the next open.
    opacity = 0
    apps = catalog
    switchMode("")
  }

  function switchMode(prefix) {
    recall = null
    detachAnswer()
    registry.clear()
    input.clear()
    reset()
    if (prefix) complete({completion: prefix})
  }

  function start(catalog) {
    prepare(catalog)
    input.forceActiveFocus()
    opacity = 1
  }

  function reset() {
    shelfHintIndex = -1
    error = ""
    actionApp = null
    confirmation = null
    select(0)
  }

  function navigate(step) {
    select(selected + step, true)
    if (!expanded) shelfHintIndex = selected
  }

  function select(index, navigating = false) {
    error = ""
    selected = Math.max(0, Math.min(index, choices.length - 1))
    selectedTarget = current
    // Snap interrupted keyboard scrolls to the nearest row on reversal.
    const viewportTop = scroll.running
      ? list.originY + Math.round((list.contentY - list.originY) / rowHeight) * rowHeight
      : list.contentY
    scroll.stop()
    if (expanded && choices.length) {
      list.forceLayout()
      if (!navigating || reducedMotion || list.height < rowHeight) {
        list.positionViewAtIndex(selected, ListView.Contain)
        return
      }
      list.cancelFlick()
      const top = list.originY + selected * rowHeight
      const target = Math.min(top, Math.max(viewportTop, top + rowHeight - list.height))
      if (target !== list.contentY) {
        scroll.to = target
        scroll.start()
      }
    }
  }

  function detailFor(choice, chosen) {
    if (!actionApp && registry.prefix === "clip:" && chosen && choice)
      return "Ctrl+P " + (choice.pinned ? "unpin" : "pin") + " · Ctrl+Del delete · " + choice.detail
    return [choice?.provider?.name, choice?.detail].filter(Boolean).join(" · ")
  }

  function showActions(index) {
    const target = matches[index]
    if (!target || answer || registry.discovering || confirmation || actionApp) return
    const actions = Actions.menu(target, registry.plugin ?? target.provider, input.text)
    if (!actions.length) return
    shelfHintIndex = -1
    error = ""
    actionApp = {target, actions}
    select(0)
    input.forceActiveFocus()
  }

  function back() {
    const index = matches.indexOf(actionApp.target)
    actionApp = null
    error = ""
    select(index)
    input.forceActiveFocus()
  }

  function complete(choice) {
    input.text = (choice.provider ? choice.provider.keyword + ": " : "") + choice.completion
    input.cursorPosition = input.length
    input.forceActiveFocus()
  }

  function activate(choice, delivery = "inline") {
    if (!choice || error || answer || !choices.includes(choice)) return
    if (actionApp && choice.operation) {
      const target = actionApp.target
      back()
      switch (choice.operation) {
        case "clipboard": controller.clipboardService.change(choice.value, target.key); break
        case "complete": complete(target); break
        case "query": input.text = choice.value; break
        case "delivery": registry.plugin.activate(target, choice.value); break
        case "review": launch(Object.assign({}, target, {review: true})); break
        default: secondary(choice.operation, choice.value)
      }
      return
    }
    const provider = registry.plugin ?? choice.provider
    if (registry.discovering) complete(choice)
    else if (choice.submitQuery !== undefined) registry.runQuery(choice.submitQuery, true)
    else if (delivery === "tool" && choice.parentUrl) launch(Object.assign({}, choice, {url: choice.parentUrl}))
    else if (provider && choice.confirm === true) {
      registry.stop()
      confirmation = Object.assign({}, choice, {confirm: false, name: "Confirm " + choice.name.toLowerCase(),
        detail: "Unsaved work may be lost. Press Escape to cancel."})
      select(0)
    } else if (provider?.keepOpen) provider.activate(choice, delivery)
    else launch(choice)
  }

  Connections {
    target: picker.controller.clipboardService ?? null
    function onChanged(action) {
      if (picker.registry.prefix !== "clip:") return
      const key = picker.current?.key
      const index = picker.selected
      picker.registry.plugin.invalidate()
      picker.registry.runQuery(input.text)
      picker.restoreSelection = {key, index}
    }
  }
  property var restoreSelection: null
  onChoicesChanged: {
    // Late replies add rows but retain existing objects for this query.
    if (!registry.prefix && !actionApp && !confirmation) {
      const index = choices.indexOf(selectedTarget)
      if (index >= 0 && index !== selected) select(index)
      else if (!selectedTarget) selectedTarget = choices[0] ?? null
    }
    if (!restoreSelection) return
    const target = restoreSelection
    restoreSelection = null
    if (registry.prefix !== "clip:") return
    const index = choices.findIndex(row => row.key === target.key)
    select(index < 0 ? target.index : index)
  }

  function handleKey(event) {
    const key = event.key
    const ctrl = event.modifiers & Qt.ControlModifier
    // An exclusive keyboard grab can route launcher shortcuts here.
    if (key === Qt.Key_D && event.modifiers === Qt.MetaModifier) {
      if (!event.isAutoRepeat) switchMode("")
    } else if (key === Qt.Key_C && event.modifiers === (Qt.MetaModifier | Qt.ControlModifier)) {
      if (!event.isAutoRepeat) switchMode("clip:")
    } else if (key === Qt.Key_Escape) {
      if (confirmation) {
        confirmation = null
        select(0)
      } else if (actionApp) back()
      else dismiss()
    } else if (!expanded && hasShelf && event.modifiers === Qt.ControlModifier
               && key >= Qt.Key_1 && key < Qt.Key_1 + shelfApps.length) {
      if (!event.isAutoRepeat) activate(matches[key - Qt.Key_1])
    } else if (ctrl && key === Qt.Key_O) {
      if (!event.isAutoRepeat) {
        if (actionApp) back()
        else showActions(selected)
      }
    } else if (actionApp && key === Qt.Key_Backspace) {
      back()
    } else if (!actionApp && registry.prefix === "clip:" && ctrl && (key === Qt.Key_P || key === Qt.Key_Delete)) {
      if (current && !event.isAutoRepeat)
        controller.clipboardService.change(key === Qt.Key_Delete ? "delete" : current.pinned ? "unpin" : "pin", current.key)
    } else if (!actionApp && (key === Qt.Key_Up || key === Qt.Key_Down) && ["ai:", "ask:"].includes(registry.prefix)) {
      if (input.inputMethodComposing) return
      recallQuestion(key === Qt.Key_Up ? 1 : -1)
    } else if (answer) {
      if (ctrl && key === Qt.Key_Period) {
        answer.stop()
        detachAnswer()
      } else if (ctrl && key === Qt.Key_C && (event.modifiers & Qt.ShiftModifier)) {
        answer.copy()
      } else if (key === Qt.Key_PageUp || key === Qt.Key_PageDown) {
        (response.item as AiAnswer)?.scroll((key === Qt.Key_PageUp ? -1 : 1) * Math.max(40, response.height - 64))
      } else if (key !== Qt.Key_Return && key !== Qt.Key_Enter) return
    } else if (key === Qt.Key_Backspace && registry.plugin && !input.length && !input.inputMethodComposing) {
      registry.clear()
      reset()
    } else if (key === Qt.Key_Menu || (key === Qt.Key_F10 && (event.modifiers & Qt.ShiftModifier))) {
      showActions(selected)
    } else if (key === Qt.Key_Up || (ctrl && key === Qt.Key_K) || (!expanded && key === Qt.Key_Left)) {
      navigate(-1)
    } else if (key === Qt.Key_Down || (ctrl && key === Qt.Key_J) || (!expanded && key === Qt.Key_Right)) {
      navigate(1)
    } else if (key === Qt.Key_Tab && !confirmation && (registry.prefix || current?.provider)) {
      if (current?.completion !== undefined && !event.isAutoRepeat) complete(current)
    } else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
      if (!event.isAutoRepeat) activate(current, ctrl ? "tool" : (event.modifiers & Qt.ShiftModifier) ? "notify" : "inline")
    } else {
      return
    }
    event.accepted = true
  }

  // Keep the native window fixed so the caret stays still. X11 needs the
  // animated outline separately to exclude transparent pixels from blur.
  readonly property alias surfaceHeight: surface.height
  readonly property var shelfFrame: surface.curved ? outline.frame : null

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onClicked: picker.dismiss()
  }

  Item {
    id: surface
    readonly property bool curved: picker.hasShelf || height > picker.header + 14
    // Leave room for both bends and a short flat between them.
    readonly property real resultInset: Math.min(Design.radius.panel + outline.shoulderWidth + 9,
      Math.max(0, (width - 320) / 2))
    objectName: "pickerSurface"
    width: picker.width
    height: Math.min(picker.height, picker.header + (picker.expanded
      ? picker.resultsHeight + Design.panel.padding : picker.hasShelf ? picker.shelfHeight : 0))
    clip: true
    readonly property bool animate: picker.visible && picker.opacity > 0 && !picker.reducedMotion
    property real expansion: picker.expanded ? 1 : 0
    Behavior on expansion {
      enabled: surface.animate
      NumberAnimation { duration: Design.motion.morphEnter; easing.type: Easing.OutCubic }
    }
    Behavior on height {
      enabled: surface.animate
      NumberAnimation { duration: Design.motion.morphEnter; easing.type: Easing.OutCubic }
    }

    PanelSurface {
      anchors.fill: parent
      visible: !surface.curved
      controller: picker.controller
    }

    // Reverse the bar silhouette: the search field is the wide body and
    // the shelf widens into a results panel with shallow shoulders.
    MorphingSurface {
      id: outline
      visible: surface.curved
      anchors.fill: parent
      transform: Scale { origin.y: outline.height / 2; yScale: -1 }
      controller: picker.controller
      reducedMotion: picker.reducedMotion
      progress: 1
      capRadius: Design.radius.panel
      readonly property real depth: Math.max(1, height - picker.header)
      readonly property real shelfInset: picker.hasShelf ? (width - picker.shelfWidth) / 2 : 0
      readonly property real inset: shelfInset + (surface.resultInset - shelfInset) * surface.expansion
      trigger: Qt.rect(inset, 0, width - 2 * inset, Math.max(1, depth - 14))
      body: Qt.rect(0, depth, width, picker.header)
    }

    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.AllButtons
      onClicked: mouse => {
        if (mouse.y > picker.header && (mouse.x < outline.inset || mouse.x > width - outline.inset))
          picker.dismiss()
        else
          input.forceActiveFocus()
      }
    }

    LucideIcon {
      objectName: "pickerModeIcon"
      x: Design.panel.padding + 4
      y: (picker.header - height) / 2
      width: Design.icon.section
      height: width
      visible: !picker.actionApp
      source: picker.controller.icon(picker.registry.plugin?.icon ?? "search")
      color: picker.controller.controlActiveIcon
    }
    NotificationButton {
      x: Design.panel.padding - 2
      y: Design.panel.padding
      visible: !!picker.actionApp
      controller: picker.controller
      iconName: "chevron-left"
      description: "Back to results"
      quiet: true
      keyboardEnabled: false
      onClicked: picker.back()
    }
    SettingsTextField {
      id: input
      objectName: "pickerInput"
      x: 54
      y: Design.panel.padding
      width: Math.max(1, closeButton.x - x - 8)
      height: Design.panel.headerHeight
      padding: 0
      rightPadding: 0
      focus: true
      controller: picker.controller
      background: null
      font.pixelSize: Design.typography.heading
      placeholderText: picker.actionApp ? "Secondary Options" : picker.registry.plugin ? "" : "Search…"
      Accessible.name: picker.actionApp ? "Secondary Options"
        : picker.registry.discovering ? "Search plugins" : picker.registry.plugin?.name ?? "Search"
      Accessible.description: picker.current?.name ?? picker.registry.message
      property bool consumingPrefix: false
      onTextChanged: {
        if (consumingPrefix) return
        picker.recall = null
        picker.detachAnswer()
        const query = picker.registry.update(text)
        if (query !== undefined) {
          // The registry already submitted this query, including pasted text.
          consumingPrefix = true
          text = query
          cursorPosition = length
          consumingPrefix = false
        }
        picker.reset()
      }
      property bool ctrlHeld: false
      onActiveFocusChanged: if (!activeFocus) ctrlHeld = false
      Keys.onPressed: event => {
        if (event.key === Qt.Key_Control) ctrlHeld = true
        picker.handleKey(event)
      }
      Keys.onReleased: event => {
        if (event.key === Qt.Key_Control && !event.isAutoRepeat) ctrlHeld = false
      }
    }
    NotificationButton {
      id: closeButton
      x: picker.width - width - Design.panel.padding
      y: Design.panel.padding
      controller: picker.controller
      iconName: "x"
      iconSize: Design.icon.header
      description: "Close application picker"
      keyboardEnabled: false
      onClicked: picker.dismiss()
    }

    Row {
      id: shelf
      objectName: "pickerShelf"
      opacity: 1 - surface.expansion
      visible: opacity > 0
      enabled: !picker.expanded
      anchors.horizontalCenter: parent.horizontalCenter
      y: surface.height - picker.shelfHeight + 8
      Repeater {
        model: picker.shelfApps.length
        delegate: Choice {
          required property int index
          position: index
          compact: true
          width: Math.min(64, (picker.shelfWidth - 24) / Math.max(1, picker.shelfApps.length))
          height: 48
        }
      }
    }

    // Morph the viewport without reflowing or scrolling the outgoing rows.
    Item {
      id: viewport
      x: Design.panel.padding + outline.inset
      y: picker.header
      width: Math.max(0, picker.width - 2 * x)
      height: Math.max(0, surface.height - y - Design.panel.padding)
      clip: true
    }
    Loader {
      id: response
      anchors.fill: viewport
      active: !!picker.answer
      sourceComponent: AiAnswer {
        controller: picker.controller
        job: picker.answer
        onCloseRequested: picker.detachAnswer()
      }
    }
    ListView {
      id: list
      parent: viewport
      objectName: "pickerResults"
      opacity: surface.expansion
      // Only six rows fit. Recycle rows as they leave the viewport instead
      // of also populating Qt's default buffer with offscreen results.
      reuseItems: true
      cacheBuffer: 0
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.max(0, picker.width - 2 * (Design.panel.padding + surface.resultInset))
      height: Math.max(0, Math.min(picker.heightForRows(displayedChoices.length),
        picker.height - picker.header - Design.panel.padding) - picker.footerHeight)
      onMovementStarted: scroll.stop()
      NumberAnimation {
        id: scroll
        target: list
        property: "contentY"
        duration: Design.motion.hover
        easing.type: Easing.OutCubic
      }
      enabled: picker.expanded
      visible: (picker.expanded || opacity > 0) && !picker.error && !picker.answer
      // Keep the outgoing rows during the morph, then release their data.
      property var displayedChoices: []
      Binding on displayedChoices {
        when: !list.visible || (picker.expanded && picker.choices !== picker.shelfApps)
        value: list.visible ? picker.choices : []
        restoreMode: Binding.RestoreNone
      }
      // An integer model rebuilds every visible delegate whenever the count
      // changes. Keep the surviving positions and update their choices in place.
      model: ListModel { id: positions }
      readonly property int resultCount: visible ? displayedChoices.length : 0
      onResultCountChanged: {
        const start = positions.count
        if (resultCount < start) positions.remove(resultCount, start - resultCount)
        else if (resultCount > start)
          positions.append(Array.from({length: resultCount - start}, (_, i) => ({position: start + i})))
      }
      boundsBehavior: Flickable.StopAtBounds
      clip: true
      currentIndex: -1
      keyNavigationEnabled: false
      Controls.ScrollBar.vertical: Controls.ScrollBar {}
      delegate: Choice {
        width: list.width
        height: picker.rowHeight
        ListView.onPooled: pooled = true
        ListView.onReused: pooled = false
      }
    }
    Item {
      parent: viewport
      anchors.horizontalCenter: parent.horizontalCenter
      y: list.height
      width: list.width
      height: picker.footerHeight
      visible: list.visible && picker.expanded && !!footer.text
      opacity: list.opacity
      Rectangle {
        width: parent.width
        height: Design.stroke.outline
        color: picker.controller.controlBorder
      }
      Text {
        id: footer
        objectName: "pickerDetail"
        anchors.centerIn: parent
        width: Math.max(0, parent.width - 2 * Design.spacing.section)
        text: picker.detailFor(picker.current, true)
        textFormat: Text.PlainText
        elide: Text.ElideRight
        font.family: picker.controller.fontFamily
        font.pixelSize: Design.typography.caption
        color: picker.controller.controlSecondaryText
      }
      HoverHandler { id: footerHover }
      SettingsHint {
        controller: picker.controller
        requested: footerHover.hovered && footer.truncated && !["file:", "clip:"].includes(picker.registry.prefix)
        text: footer.text
      }
    }
    Text {
      x: Design.panel.padding + surface.resultInset
      y: picker.header
      width: picker.width - 2 * x
      height: picker.heightForRows(1)
      visible: !!picker.error || (picker.searching && !picker.current)
      text: picker.error || (picker.registry.prefix ? picker.registry.message : picker.registry.pendingGlobal ? "Searching…" : "No results")
      textFormat: Text.PlainText
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      wrapMode: Text.Wrap
      color: picker.error || picker.registry.failed ? picker.controller.controlWarningText : picker.controller.controlSecondaryText
      font.family: picker.controller.fontFamily
      font.pixelSize: Design.typography.body
    }
  }

  component Choice: Item {
    id: row
    required property int position
    property bool compact: false
    property bool pooled: false
    readonly property bool chosen: !pooled && position === picker.selected
    readonly property string shortcut: compact ? "Ctrl+" + (position + 1) : ""
    // Pooled delegates stay alive. Drop thumbnails, text and press targets
    // until the view assigns the row a new position.
    readonly property var choice: pooled ? null : compact ? picker.shelfApps[position] : list.displayedChoices[position]
    onChoiceChanged: area.target = null
    readonly property string name: choice?.timerDue
      ? Alarms.remaining(choice.timerDue, countdown.now || Date.now()) + " left · " + choice.name
      : choice?.name ?? ""
    readonly property string detail: picker.detailFor(choice, chosen)
    Accessible.role: Accessible.ListItem
    Accessible.name: name
    Accessible.description: (shortcut ? shortcut + ". " : "") + detail
    Accessible.selected: chosen
    Accessible.onPressAction: picker.activate(choice)

    Rectangle {
      anchors.fill: parent
      anchors.leftMargin: row.compact ? 3 : 0
      anchors.rightMargin: anchors.leftMargin
      radius: row.compact ? Design.radius.menu : Design.radius.card
      color: Design.actionFill(picker.controller, row.chosen, area.containsMouse, area.pressed, "transparent")
      Behavior on color {
        enabled: surface.animate && !row.compact && !row.pooled
        ColorAnimation { duration: Design.motion.morphExit }
      }
      border.width: row.compact && row.chosen ? Design.stroke.focus : 0
      border.color: picker.controller.controlActiveIcon
    }
    Item {
      x: row.compact ? (row.width - width) / 2 : (60 - width) / 2
      anchors.verticalCenter: parent.verticalCenter
      width: row.compact ? Math.min(32, row.width - 8) : 28
      height: width
      PickerDocumentIcon {
        id: documentIcon
        anchors.fill: parent
        filename: picker.registry.prefix === "file:" && row.choice?.directory === false ? row.name : ""
      }
      Image {
        id: image
        anchors.fill: parent
        sourceSize: Qt.size(width, height)
        source: {
          if (documentIcon.label || resultSymbol.mediaSymbol) return ""
          if (row.choice?.thumbnail) return row.choice.thumbnail
          if (picker.registry.prefix === "file:" && row.choice?.icon === "application-pdf")
            return Qt.resolvedUrl("pdf.svg")
          const icon = row.choice?.icon ? picker.iconPath(row.choice.icon) : ""
          if (resultSymbol.videoFile) return icon
          return icon || (row.choice?.fallbackIcon ? picker.iconPath(row.choice.fallbackIcon) : "")
        }
        asynchronous: !!row.choice?.thumbnail
        cache: !row.choice?.thumbnail
        fillMode: Image.PreserveAspectFit
      }
      LucideIcon {
        id: resultSymbol
        readonly property string fileIcon: picker.registry.prefix === "file:" ? (row.choice?.icon ?? "") : ""
        readonly property bool videoFile: fileIcon.startsWith("video-")
        readonly property string mediaSymbol: fileIcon.startsWith("image-") ? "file-image"
          : fileIcon.startsWith("audio-") ? "music" : ""
        readonly property string symbolName: {
          if (videoFile && image.status !== Image.Ready) return "film"
          return mediaSymbol || row.choice?.symbol || ""
        }
        anchors.centerIn: parent
        width: Math.min(parent.width, Design.icon.section)
        height: width
        visible: !!symbolName
        source: symbolName ? picker.controller.icon(symbolName) : ""
        color: picker.controller.controlActiveIcon
      }
      Text {
        anchors.centerIn: parent
        visible: !documentIcon.label && !resultSymbol.symbolName && image.status !== Image.Ready
        text: row.choice?.glyph || row.name.charAt(0).toUpperCase()
        textFormat: Text.PlainText
        color: picker.controller.controlPrimaryText
        font.family: picker.controller.fontFamily
        font.pixelSize: row.choice?.glyph ? Math.min(26, parent.height) : Design.typography.heading
        font.bold: true
      }
    }
    Text {
      id: shortcutLabel
      objectName: row.compact ? "pickerShortcut" + row.position : ""
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.top: parent.bottom
      visible: input.ctrlHeld && !!row.shortcut
      width: Math.max(1, row.width - Design.spacing.small)
      horizontalAlignment: Text.AlignHCenter
      TextMetrics {
        id: shortcutMetrics
        font: shortcutLabel.font
        text: row.shortcut
      }
      text: shortcutMetrics.advanceWidth > width ? String(row.position + 1) : row.shortcut
      font.family: picker.controller.fontFamily
      font.pixelSize: Design.typography.caption
      color: picker.controller.controlSecondaryText
    }
    Text {
      id: title
      visible: !row.compact
      x: 60
      anchors.verticalCenter: parent.verticalCenter
      width: Math.max(0, enterHint.x - Design.spacing.row - x)
      text: row.name
      textFormat: Text.PlainText
      maximumLineCount: ["define:", "tr:"].includes(picker.registry.prefix) ? 2 : 1
      wrapMode: maximumLineCount > 1 ? Text.Wrap : Text.NoWrap
      elide: Text.ElideRight
      font.family: picker.controller.fontFamily
      font.pixelSize: Design.typography.body
      color: picker.controller.controlPrimaryText
    }
    Text {
      id: enterHint
      anchors.right: parent.right
      anchors.rightMargin: actionsButton.available ? 52 : Design.spacing.section
      anchors.verticalCenter: parent.verticalCenter
      visible: row.chosen && !row.compact
      text: "↵"
      color: picker.controller.controlPrimaryText
      font.family: picker.controller.fontFamily
      font.pixelSize: Design.typography.heading
    }
    MouseArea {
      id: area
      anchors.fill: parent
      anchors.rightMargin: actionsButton.visible ? row.width - actionsButton.x : 0
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: Qt.PointingHandCursor
      hoverEnabled: true
      property var target
      // Qt sends a position change on entry even if the window just
      // appeared under a stationary pointer. Wait for actual movement.
      property bool entering: false
      onEntered: entering = true
      onPositionChanged: {
        if (row.compact && !entering && containsMouse)
          picker.shelfHintIndex = row.position
        entering = false
      }
      onExited: if (row.compact && picker.shelfHintIndex === row.position) picker.shelfHintIndex = -1
      onPressed: target = row.choice
      onClicked: mouse => {
        if (!target || target !== row.choice) return
        if (mouse.button === Qt.RightButton) picker.showActions(row.position)
        else picker.activate(target)
      }
    }
    NotificationButton {
      id: actionsButton
      readonly property bool available: !picker.actionApp && !picker.confirmation && !picker.registry.discovering && !row.compact && !!row.choice
      visible: available && row.chosen
      anchors.right: parent.right
      anchors.rightMargin: Design.spacing.small
      anchors.verticalCenter: parent.verticalCenter
      controller: picker.controller
      iconName: "ellipsis"
      description: "Secondary Options for " + row.name + " (Ctrl+O)"
      quiet: true
      keyboardEnabled: false
      onClicked: picker.showActions(row.position)
    }
    SettingsHint {
      controller: picker.controller
      requested: row.compact ? picker.shelfHintIndex === row.position
        : !["file:", "clip:"].includes(picker.registry.prefix) && (area.containsMouse || row.chosen)
          && title.truncated
      text: row.name + (shortcutLabel.visible && shortcutLabel.text !== row.shortcut ? " (" + row.shortcut + ")" : "")
    }
  }
}

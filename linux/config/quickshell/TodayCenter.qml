pragma ComponentBehavior: Bound

import Quickshell.Services.Mpris
import QtQuick
import "DesignTokens.js" as Design
import QtQuick.Controls.Basic as Controls
import Qt5Compat.GraphicalEffects

PinnableCenter {
  id: popup

  surface.bodyLeft: Math.max(0, Math.round((popup.panel.width - popup.width) / 2))
  onPreparing: fresh => {
    if (!fresh) return
    popup.resetMonth()
    popup.detailsExpanded = false
    scroll.contentY = 0
    popup.weather?.refresh()
    popup.quote?.refresh()
  }

  required property var weather
  required property var quote
  property bool detailsExpanded: false
  property string selectedMediaPlayerKey: ""
  readonly property date today: controller.currentDate
  readonly property string todayKey: today.toDateString()
  property date displayedMonth: new Date(today.getFullYear(), today.getMonth(), 1, 12)
  readonly property var days: popup.calendarDays()
  readonly property bool currentMonth: displayedMonth.getFullYear() === today.getFullYear() && displayedMonth.getMonth() === today.getMonth()
  readonly property real width: Math.max(1, Math.min(640, (panel.screen ? panel.screen.width : panel.width) - 24))
  readonly property bool stacked: width < 520
  readonly property real availableHeight: Math.max(1, (panel.screen ? panel.screen.height : 768) - panel.height - 24)
  readonly property real height: Math.min(availableHeight, sections.implicitHeight + todayHeader.height + 3 * Design.panel.padding)
  readonly property var activeMediaPlayer: popup.selectMediaPlayer()
  readonly property var inactiveMediaPlayers: popup.otherMediaPlayers()

  function availableMediaPlayers() {
    return Mpris.players.values.filter(player => player.ready && player.canControl)
  }

  function mediaPlayerKey(player) {
    return player.dbusName || String(player.uniqueId)
  }

  function selectMediaPlayer() {
    const players = popup.availableMediaPlayers()
    return players.find(player => popup.mediaPlayerKey(player) === popup.selectedMediaPlayerKey)
      || players.find(player => player.isPlaying)
      || players.find(player => player.trackTitle !== "")
      || players[0] || null
  }

  function otherMediaPlayers() {
    const active = popup.activeMediaPlayer
    if (!active)
      return []
    const others = popup.availableMediaPlayers().filter(player =>
      popup.mediaPlayerKey(player) !== popup.mediaPlayerKey(active))
    // Two applications can be playing the same track independently.
    return others.filter(player => player.isPlaying)
      .concat(others.filter(player => !player.isPlaying && player.trackTitle).slice(0, 2))
  }

  function activateMediaPlayer(player) {
    const current = popup.activeMediaPlayer
    if (!player || current === player || !popup.availableMediaPlayers().includes(player))
      return

    if (player.isPlaying) {
      popup.selectedMediaPlayerKey = popup.mediaPlayerKey(player)
      return
    }

    if (current && current.isPlaying) {
      if (current.canPause)
        current.pause()
      else if (current.canTogglePlaying)
        current.togglePlaying()
    }

    popup.selectedMediaPlayerKey = popup.mediaPlayerKey(player)
    if (player.canRaise)
      player.raise()
    if (!player.isPlaying && player.canPlay)
      player.play()
    else if (!player.isPlaying && player.canTogglePlaying)
      player.togglePlaying()
  }

  function toggleMediaPlayback(player) {
    if (player.canTogglePlaying)
      player.togglePlaying()
    else if (player.isPlaying && player.canPause)
      player.pause()
    else if (!player.isPlaying && player.canPlay)
      player.play()
  }

  function hasMediaProgress(player) {
    return player && player.positionSupported && player.lengthSupported
      && Number.isFinite(player.length) && player.length > 0
  }

  function mediaProgress(player) {
    return popup.hasMediaProgress(player)
      ? Math.max(0, Math.min(1, player.position / player.length)) : 0
  }

  function formatMediaTime(seconds) {
    if (!Number.isFinite(seconds) || seconds < 0)
      return "0:00"
    const time = Math.floor(seconds)
    const minutes = Math.floor(time / 60)
    const remainder = String(time % 60).padStart(2, "0")
    return time >= 3600 ? Math.floor(time / 3600) + ":" + String(minutes % 60).padStart(2, "0") + ":" + remainder
      : minutes + ":" + remainder
  }

  function seekMediaPlayer(player, fraction) {
    if (popup.hasMediaProgress(player) && player.canSeek && Number.isFinite(fraction))
      player.position = Math.max(0, Math.min(1, fraction)) * player.length
  }

  Timer {
    interval: 1000
    repeat: true
    running: popup.visible && popup.hasMediaProgress(popup.activeMediaPlayer) && popup.activeMediaPlayer.isPlaying
    onTriggered: popup.activeMediaPlayer.positionChanged()
  }

  function resetMonth() {
    popup.displayedMonth = new Date(popup.today.getFullYear(), popup.today.getMonth(), 1, 12)
  }

  function changeMonth(delta) {
    popup.requestOpen(true)
    popup.displayedMonth = new Date(popup.displayedMonth.getFullYear(), popup.displayedMonth.getMonth() + delta, 1, 12)
  }

  function goToday() {
    popup.requestOpen(true)
    popup.resetMonth()
  }

  function calendarDays() {
    const year = popup.displayedMonth.getFullYear()
    const month = popup.displayedMonth.getMonth()
    const firstDay = popup.controller?.preferences?.value("clock.firstDay", 1) ?? 1
    const offset = (new Date(year, month, 1, 12).getDay() - firstDay + 7) % 7
    // Use local noon for each civil day, including weeks that cross a DST change.
    return Array.from({ length: 42 }, (_, index) => new Date(year, month, index - offset + 1, 12))
  }

  function forecastDate(value) {
    // This date denotes the city's day, not a UTC instant. Parse at local noon.
    const parts = value.split("-")
    return new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]), 12)
  }

  function updatedText() {
    if (!popup.weather.updatedAt)
      return ""
    const minutes = Math.max(0, Math.floor((popup.today.getTime() / 1000 - popup.weather.updatedAt) / 60))
    return minutes < 1 ? "Updated just now" : minutes < 60 ? "Updated " + minutes + " min ago" : minutes < 1440 ? "Updated " + Math.floor(minutes / 60) + " h ago" : "Updated " + Math.floor(minutes / 1440) + " d ago"
  }

  component Label: Text {
    color: popup.controller.controlSecondaryText
    font.family: popup.controller.fontFamily
    font.pixelSize: 11
    textFormat: Text.PlainText
    elide: Text.ElideRight
  }

  component MediaLabel: Label {
    id: metadata
    activeFocusOnTab: activeFocus || (popup.pinned && truncated)
    HoverHandler { id: metadataHover }
    SettingsHint {
      controller: popup.controller
      requested: metadata.truncated && (metadataHover.hovered || metadata.activeFocus)
      text: metadata.text
    }
  }

  component TransportAction: Action {
    property var pressedPlayer: undefined
    signal invoke(var player)
    onPressed: pressedPlayer = popup.activeMediaPlayer
    onCanceled: pressedPlayer = undefined
    onClicked: {
      const player = popup.activeMediaPlayer
      const same = pressedPlayer === undefined || pressedPlayer === player
      pressedPlayer = undefined
      if (player && same) invoke(player)
    }
  }

  component Action: Controls.AbstractButton {
    id: action
    property string iconName: ""
    property color iconColor: popup.controller.controlSecondaryText
    property bool highlighted: false
    property bool overArtwork: false
    implicitWidth: iconName ? 32 : Math.max(56, actionLabel.implicitWidth + 16)
    implicitHeight: 32
    opacity: enabled ? 1 : 0.55
    hoverEnabled: true
    focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
    Accessible.name: text
    background: Rectangle {
      radius: action.highlighted ? width / 2 : 10
      color: action.highlighted ? (action.down ? "#BFD4EA" : action.hovered ? "white" : "#E4EDF7")
        : action.overArtwork ? (action.down ? "#50FFFFFF" : action.hovered ? "#30FFFFFF" : "transparent")
        : Design.actionFill(popup.controller, false, action.hovered, action.down, "transparent")
      border.width: action.visualFocus ? Design.stroke.focus : 0
      border.color: popup.controller.controlActiveIcon
    }
    contentItem: Item {
      Label {
        id: actionLabel
        anchors.centerIn: parent
        visible: !action.iconName
        text: action.text
        color: popup.controller.controlPrimaryText
      }
      LucideIcon {
        anchors.centerIn: parent
        width: 16
        height: 16
        visible: action.iconName !== ""
        source: action.iconName ? popup.controller.icon(action.iconName) : ""
        color: action.iconColor
      }
    }
    Controls.ToolTip {
      parent: action
      x: action.width - implicitWidth
      y: -implicitHeight - 6
      visible: (action.hovered || action.visualFocus) && action.iconName !== ""
      delay: Design.motion.tooltipDelay
      padding: 8
      contentItem: Label {
        text: action.text
        color: popup.controller.controlPrimaryText
      }
      background: Rectangle {
        color: popup.controller.controlSurface
        border.color: popup.controller.controlSecondaryText
        radius: 7
      }
    }
  }

  FocusScope {
    parent: popup.surface.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: popup.requestClose()
    Keys.onPressed: event => {
      if (!popup.pinned || event.modifiers !== Qt.NoModifier) return
      if (event.key === Qt.Key_PageUp) popup.changeMonth(-1)
      else if (event.key === Qt.Key_PageDown) popup.changeMonth(1)
      else if (event.key === Qt.Key_Home) popup.goToday()
      else return
      event.accepted = true
    }
    Keys.onLeftPressed: function (event) {
      event.accepted = popup.pinned
      if (popup.pinned)
        popup.changeMonth(-1)
    }
    Keys.onRightPressed: function (event) {
      event.accepted = popup.pinned
      if (popup.pinned)
        popup.changeMonth(1)
    }

    PanelHeader {
      id: todayHeader
      host: popup
      x: Design.panel.padding
      y: Design.panel.padding
      width: parent.width - 2 * x
      title: Qt.formatDate(popup.today, "d MMMM yyyy")
      subtitle: Qt.formatDate(popup.today, "dddd") + " · " + Qt.formatTime(popup.today,
        popup.controller.preferences.value("clock.hourFormat", "24") === "12" ? "h:mm AP" : "HH:mm")
      HeaderSettingsButton {
        controller: popup.controller
        description: "Clock and weather settings"
        keyboardEnabled: popup.pinned
        onActivated: popup.controller.openSystemSettings(popup.panel.screen, "weather")
      }
    }

    Flickable {
      id: scroll
      FocusReveal { view: scroll; enabled: popup.pinned }
      x: 16
      y: todayHeader.y + todayHeader.height + Design.panel.padding
      width: Math.max(1, parent.width - 32)
      height: Math.max(1, parent.height - y - Design.panel.padding)
      contentWidth: width
      contentHeight: sections.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      flickableDirection: Flickable.VerticalFlick
      Controls.ScrollBar.vertical: Controls.ScrollBar {
        policy: Controls.ScrollBar.AsNeeded
      }

      Column {
        id: sections
        width: scroll.width - (scroll.contentHeight > scroll.height ? 12 : 0)
        spacing: 16

        Rectangle {
          width: parent.width
          height: columns.implicitHeight + 24
          color: popup.controller.controlSurface
          radius: 18

          Grid {
            id: columns
            x: 12
            y: 12
            width: parent.width - 24
            columns: popup.stacked ? 1 : 2
            columnSpacing: 20
            rowSpacing: 20

            Column {
              id: calendar
              width: popup.stacked || !popup.weather ? columns.width : (columns.width - columns.columnSpacing) * 0.57
              spacing: 10

              Row {
                width: parent.width
                spacing: 4
                Label {
                  id: monthLabel
                  objectName: "calendarMonth"
                  width: parent.width - 72 - (todayButton.visible ? todayButton.width + parent.spacing : 0)
                  anchors.verticalCenter: parent.verticalCenter
                  TextMetrics {
                    id: fullMonth
                    font: monthLabel.font
                    text: Qt.formatDate(popup.displayedMonth, "MMMM yyyy")
                  }
                  text: fullMonth.advanceWidth <= width ? fullMonth.text : Qt.formatDate(popup.displayedMonth, "MMM yyyy")
                  Accessible.name: fullMonth.text
                  color: popup.controller.controlPrimaryText
                  font.pixelSize: 14
                }
                Action {
                  id: todayButton
                  objectName: "calendarToday"
                  visible: !popup.currentMonth
                  text: "Today"
                  iconName: calendar.width < 285 ? "calendar" : ""
                  onClicked: {
                    const restoreFocus = activeFocus
                    popup.goToday()
                    if (restoreFocus) nextMonth.forceActiveFocus()
                  }
                }
                Action {
                  text: "Previous month"
                  iconName: "chevron-left"
                  onClicked: popup.changeMonth(-1)
                }
                Action {
                  id: nextMonth
                  objectName: "calendarNext"
                  text: "Next month"
                  iconName: "chevron-right"
                  onClicked: popup.changeMonth(1)
                }
              }

              Row {
                width: parent.width
                Repeater {
                  model: popup.controller.preferences.value("clock.firstDay", 1) === 0
                    ? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"] : ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                  delegate: Label {
                    required property string modelData
                    width: calendar.width / 7
                    horizontalAlignment: Text.AlignHCenter
                    font.pixelSize: 10
                    text: modelData
                  }
                }
              }

              Grid {
                id: dates
                property Item hoveredDate: null
                SettingsHint {
                  parent: dates.hoveredDate || dates
                  controller: popup.controller
                  requested: !!dates.hoveredDate
                  text: dates.hoveredDate?.Accessible.name ?? ""
                }
                width: parent.width
                columns: 7
                rowSpacing: 4
                Repeater {
                  model: 42
                  delegate: Item {
                    id: dayCell
                    required property int index
                    readonly property var date: popup.days[index]
                    readonly property bool today: date.toDateString() === popup.todayKey
                    readonly property bool weekend: date.getDay() === 0 || date.getDay() === 6
                    readonly property bool inMonth: date.getMonth() === popup.displayedMonth.getMonth()
                    objectName: "calendarDay:" + index
                    Accessible.role: Accessible.StaticText
                    Accessible.name: (today ? "Today, " : "") + Qt.formatDate(date, "dddd, d MMMM yyyy")
                    width: calendar.width / 7
                    height: 30
                    Rectangle {
                      anchors.centerIn: parent
                      width: Math.min(30, parent.width)
                      height: 30
                      radius: 15
                      color: dayCell.today ? popup.controller.controlActive : "transparent"
                    }
                    Label {
                      anchors.centerIn: parent
                      Accessible.ignored: true
                      text: dayCell.date.getDate()
                      font.pixelSize: 12
                      font.bold: dayCell.today
                      opacity: dayCell.inMonth || dayCell.today ? 1 : 0.5
                      color: dayCell.today || (dayCell.inMonth && !dayCell.weekend)
                        ? popup.controller.controlPrimaryText : popup.controller.controlSecondaryText
                    }
                    HoverHandler {
                      enabled: !dayCell.inMonth
                      onHoveredChanged: {
                        if (hovered) dates.hoveredDate = dayCell
                        else if (dates.hoveredDate === dayCell) dates.hoveredDate = null
                      }
                    }
                  }
                }
              }

            }

            Repeater {
              model: popup.weather ? 1 : 0
              delegate: Column {
                id: weatherColumn
                width: popup.stacked ? columns.width : columns.width - calendar.width - columns.columnSpacing
                spacing: 8

                Label {
                  text: "Weather"
                  visible: !popup.weather.available
                  font.pixelSize: Design.typography.section
                }

                Column {
                  width: parent.width
                  spacing: 7
                  visible: popup.weather.available
                  Row {
                    width: parent.width
                    spacing: 10
                    LucideIcon {
                      width: 30
                      height: 30
                      source: popup.controller.icon(popup.weather.conditionIcon)
                      color: popup.controller.controlActiveIcon
                    }
                    Label {
                      width: parent.width - 40
                      text: Math.round(popup.weather.temperature) + (popup.weather.units === "imperial" ? "\u00b0F" : "\u00b0C")
                      font.pixelSize: 28
                      font.bold: true
                      color: popup.controller.controlPrimaryText
                    }
                  }
                  Label {
                    width: parent.width
                    text: [popup.weather.city, popup.weather.country].filter(value => value !== "").join(", ")
                    color: popup.controller.controlPrimaryText
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                  }
                  Label {
                    width: parent.width
                    text: popup.weather.description
                    wrapMode: Text.Wrap
                    elide: Text.ElideNone
                  }
                  Label {
                    width: parent.width
                    text: "Feels like " + Math.round(popup.weather.feelsLike) + (popup.weather.units === "imperial" ? "\u00b0F" : "\u00b0C")
                  }
                }

                Column {
                  width: parent.width
                  spacing: 4
                  visible: popup.weather.available && popup.weather.forecast.length > 0
                  Label {
                    text: "Forecast · low / high"
                    font.pixelSize: 10
                  }
                  Grid {
                    id: forecastGrid
                    width: parent.width
                    columns: width >= 288 ? Math.max(1, forecastDays.count) : 1
                    spacing: Design.spacing.tight
                    Repeater {
                      id: forecastDays
                      model: popup.weather.available ? popup.weather.forecast.slice(0, 3) : []
                      delegate: Grid {
                        id: forecastRow
                        required property var modelData
                        objectName: "forecast:" + modelData.date
                        readonly property string unit: popup.weather.units === "imperial" ? "°F" : "°C"
                        readonly property string outlook: Qt.formatDate(popup.forecastDate(modelData.date), "dddd, d MMMM")
                          + " · " + modelData.condition
                        readonly property bool stacked: forecastGrid.columns > 1
                        width: (forecastGrid.width + forecastGrid.spacing) / forecastGrid.columns - forecastGrid.spacing
                        columns: stacked ? 1 : 3
                        horizontalItemAlignment: Grid.AlignHCenter
                        verticalItemAlignment: Grid.AlignVCenter
                        columnSpacing: Design.spacing.small
                        rowSpacing: Design.spacing.tight
                        Accessible.role: Accessible.StaticText
                        Accessible.name: outlook + ", low " + Math.round(modelData.low) + unit
                          + ", high " + Math.round(modelData.high) + unit
                        HoverHandler { id: forecastHover }
                        SettingsHint {
                          controller: popup.controller
                          requested: forecastHover.hovered
                          text: forecastRow.outlook
                        }
                        Label {
                          width: forecastRow.stacked ? forecastRow.width : 32
                          horizontalAlignment: forecastRow.stacked ? Text.AlignHCenter : Text.AlignLeft
                          text: Qt.formatDate(popup.forecastDate(forecastRow.modelData.date), "ddd")
                        }
                        LucideIcon {
                          width: 18
                          height: 18
                          source: popup.controller.icon(forecastRow.modelData.icon)
                          color: popup.controller.controlSecondaryText
                        }
                        Row {
                          width: forecastRow.stacked ? forecastRow.width : forecastRow.width - 66
                          Label {
                            width: parent.width / 2
                            horizontalAlignment: Text.AlignRight
                            text: Math.round(forecastRow.modelData.low) + "\u00b0"
                          }
                          Label {
                            width: parent.width / 2
                            horizontalAlignment: Text.AlignRight
                            text: Math.round(forecastRow.modelData.high) + "\u00b0"
                            color: popup.controller.controlPrimaryText
                            font.bold: true
                          }
                        }
                      }
                    }
                  }
                }

                Label {
                  width: parent.width
                  text: popup.weather.loading ? (popup.weather.available ? "Refreshing…" : "Loading weather…")
                    : [!popup.weather.available ? "No weather data" : popup.weather.stale ? "Stale weather data" : "",
                        popup.weather.error].filter(Boolean).join(" · ")
                  color: popup.weather.stale || popup.weather.error ? popup.controller.controlWarningText : popup.controller.controlSecondaryText
                  visible: text !== ""
                  wrapMode: Text.Wrap
                  elide: Text.ElideNone
                }
                Label {
                  width: parent.width
                  text: popup.updatedText()
                  font.pixelSize: Design.typography.caption
                  visible: text !== ""
                }
                Flow {
                  width: parent.width
                  spacing: Design.spacing.tight
                  Action {
                    text: popup.weather.retryAfter > 0 ? "Retry in " + popup.weather.retryAfter + "s" : "Retry"
                    enabled: !(popup.weather.retryAfter > 0)
                    visible: !popup.weather.loading && (!popup.weather.available || popup.weather.stale || popup.weather.error !== "")
                    onClicked: {
                      popup.requestOpen(true)
                      popup.weather.refresh(true)
                    }
                  }
                  Action {
                    objectName: "weatherDetails"
                    text: popup.detailsExpanded ? "Hide details" : "Details"
                    Accessible.expanded: popup.detailsExpanded
                    visible: popup.weather.available && (weatherFacts.hasHumidity || weatherFacts.hasWind)
                    onClicked: {
                      popup.requestOpen(true)
                      popup.detailsExpanded = !popup.detailsExpanded
                    }
                  }
                }
                Flow {
                  id: weatherFacts
                  readonly property bool hasHumidity: Number.isFinite(popup.weather.humidity)
                    && popup.weather.humidity >= 0 && popup.weather.humidity <= 100
                  readonly property bool hasWind: Number.isFinite(popup.weather.wind) && popup.weather.wind >= 0
                  width: parent.width
                  spacing: Design.spacing.related
                  visible: popup.weather.available && popup.detailsExpanded
                  Label {
                    visible: weatherFacts.hasHumidity
                    text: "Humidity " + popup.weather.humidity + "%"
                  }
                  Label {
                    visible: weatherFacts.hasWind
                    text: "Wind " + popup.weather.wind + (popup.weather.units === "imperial" ? " mph" : " m/s")
                  }
                }
              }
            }
          }
        }

        Loader {
          visible: popup.activeMediaPlayer !== null
          active: popup.activeMediaPlayer !== null
          width: parent.width
          sourceComponent: MediaSection {}
        }

        Repeater {
          model: popup.quote ? 1 : 0
          delegate: Item {
            width: parent.width
            implicitHeight: quoteLayout.implicitHeight + Design.spacing.small

            Grid {
              id: quoteLayout
              x: 16
              y: Design.spacing.tight
              width: parent.width - 32
              columns: width >= 460 ? 2 : 1
              columnSpacing: 16
              rowSpacing: 10

              Row {
                id: quoteHeading
                width: quoteLayout.columns === 1 ? quoteLayout.width : 18
                spacing: 8
                LucideIcon {
                  width: 18
                  height: 18
                  source: popup.controller.icon("message-square-quote")
                  color: popup.controller.controlActiveIcon
                }
                Label {
                  text: "Quote of the day"
                  visible: quoteLayout.columns === 1
                  color: popup.controller.controlSecondaryText
                  font.pixelSize: 12
                }
              }

              Column {
                width: quoteLayout.columns === 1 ? quoteLayout.width : quoteLayout.width - quoteHeading.width - quoteLayout.columnSpacing
                spacing: 8

                Label {
                  width: parent.width
                  text: popup.quote.available ? "\u201c" + popup.quote.quote + "\u201d" : popup.quote.loading ? "Loading quote..." : "No quote available"
                  wrapMode: Text.Wrap
                  elide: Text.ElideNone
                  horizontalAlignment: Text.AlignLeft
                  font.italic: popup.quote.available
                  color: popup.controller.controlSecondaryText
                  font.pixelSize: Design.typography.body
                }
                Label {
                  width: parent.width
                  text: popup.quote.error
                  visible: text !== ""
                  wrapMode: Text.Wrap
                  horizontalAlignment: Text.AlignRight
                }
                Action {
                  anchors.right: parent.right
                  text: popup.quote.loading ? "Refreshing..." : popup.quote.retryAfter > 0 ? "Retry in " + popup.quote.retryAfter + "s" : "Retry"
                  enabled: !popup.quote.loading && popup.quote.retryAfter === 0
                  visible: popup.quote.loading || !popup.quote.available || popup.quote.error !== ""
                  onClicked: {
                    popup.requestOpen(true)
                    popup.quote.refresh(true)
                  }
                }
              }
            }
          }
        }

        component MediaSection: Rectangle {
          id: mediaSection
          readonly property bool narrow: width < 360
          readonly property bool inlineTransport: width >= 460 || (!cover.visible && !narrow)
          readonly property int cardHeight: (inlineTransport ? 88 : narrow ? 124 : 128)
            + (mediaTimeline.visible ? (inlineTransport || narrow ? 40 : 0) : 0)
          height: cardHeight + (popup.inactiveMediaPlayers.length > 0 ? 60 : 0)
          color: popup.controller.controlSurface
          radius: 18

          Rectangle {
            id: mediaCard
            width: parent.width
            height: mediaSection.cardHeight
            radius: 18
            color: "#252D3A"
            clip: true
            // OpacityMask cannot render on the software scene graph. Keep
            // controls visible there, and skip the layer for artless tracks.
            layer.enabled: artwork.visible
            layer.effect: OpacityMask {
              maskSource: Rectangle {
                width: mediaCard.width
                height: mediaCard.height
                radius: 18
              }
            }

            Image {
              id: artwork
              anchors.fill: parent
              source: popup.visible && popup.activeMediaPlayer ? popup.activeMediaPlayer.trackArtUrl : ""
              sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
              cache: true
              fillMode: Image.PreserveAspectCrop
              asynchronous: true
              visible: status === Image.Ready && GraphicsInfo.api !== GraphicsInfo.Software
            }

            Rectangle {
              anchors.fill: parent
              color: "#C91A2431"
              radius: mediaCard.radius
            }

            Image {
              id: cover
              visible: !mediaSection.narrow && status === Image.Ready
              x: 18
              y: 12
              width: 64
              height: width
              source: !mediaSection.narrow ? artwork.source : ""
              sourceSize: artwork.sourceSize
              fillMode: Image.PreserveAspectCrop
              asynchronous: true
            }

            Column {
              x: cover.visible ? cover.x + cover.width + Design.spacing.row : 18
              y: 12
              width: parent.width - x - 18 - (mediaSection.inlineTransport ? transport.width + Design.spacing.small : 0)
              spacing: 7

              Row {
                spacing: 6
                LucideIcon {
                  width: 14
                  height: 14
                  source: popup.controller.icon("disc")
                  color: "#DDE7F4"
                }
                MediaLabel {
                  width: Math.min(implicitWidth, Math.max(1, parent.parent.width - 20))
                  text: popup.activeMediaPlayer ? popup.activeMediaPlayer.identity : ""
                  elide: Text.ElideRight
                  color: "#DDE7F4"
                  font.pixelSize: 11
                }
              }

              MediaLabel {
                objectName: "mediaTitle"
                width: parent.width
                text: popup.activeMediaPlayer && popup.activeMediaPlayer.trackTitle
                  ? popup.activeMediaPlayer.trackTitle : "No track information"
                elide: Text.ElideRight
                color: "white"
                font.pixelSize: 16
                font.bold: true
              }
              MediaLabel {
                width: Math.max(1, parent.width - (mediaSection.narrow || mediaSection.inlineTransport ? 0 : 132))
                text: popup.activeMediaPlayer ? popup.activeMediaPlayer.trackArtist : ""
                elide: Text.ElideRight
                color: "#DDE7F4"
                font.pixelSize: 12
              }
            }

            Item {
              id: mediaTimeline
              x: 18
              y: mediaSection.narrow ? 125 : 87
              width: Math.max(1, parent.width - (mediaSection.narrow || mediaSection.inlineTransport ? 36 : 180))
              height: 34
              visible: popup.hasMediaProgress(popup.activeMediaPlayer)

              Item {
                id: progressTrack
                width: parent.width
                height: 18
                activeFocusOnTab: popup.pinned && seekArea.enabled
                Accessible.role: seekArea.enabled ? Accessible.Slider : Accessible.ProgressBar
                Accessible.name: "Playback position"
                Accessible.description: popup.activeMediaPlayer
                  ? popup.formatMediaTime(popup.activeMediaPlayer.position) + " of " + popup.formatMediaTime(popup.activeMediaPlayer.length) : ""
                function skip(seconds) {
                  const player = popup.activeMediaPlayer
                  if (popup.pinned && player?.canSeek && !seekArea.pressed)
                    popup.seekMediaPlayer(player, (player.position + seconds) / player.length)
                }
                Keys.onLeftPressed: skip(-5)
                Keys.onRightPressed: skip(5)
                Accessible.onIncreaseAction: skip(5)
                Accessible.onDecreaseAction: skip(-5)

                Rectangle {
                  anchors.fill: parent
                  anchors.margins: -2
                  visible: progressTrack.activeFocus
                  color: "transparent"
                  radius: 5
                  border.color: "white"
                }

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width
                  height: 3
                  radius: 2
                  color: "#70DDE7F4"
                }

                Rectangle {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width * (seekArea.previewing ? seekArea.dragFraction : popup.mediaProgress(popup.activeMediaPlayer))
                  height: 3
                  radius: 2
                  color: "white"
                  Rectangle {
                    visible: seekArea.enabled
                    anchors.verticalCenter: parent.verticalCenter
                    x: Math.max(0, Math.min(progressTrack.width - width, parent.width - width / 2))
                    width: seekArea.previewing ? 12 : 10
                    height: width
                    radius: width / 2
                    color: "white"
                  }
                }

                MouseArea {
                  id: seekArea
                  objectName: "mediaSeek"
                  anchors.fill: parent
                  enabled: popup.activeMediaPlayer && popup.activeMediaPlayer.canSeek
                  cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                  property real dragFraction: 0
                  property var dragPlayer: null
                  readonly property bool previewing: pressed && !!dragPlayer && dragPlayer === popup.activeMediaPlayer
                  Connections {
                    target: seekArea.dragPlayer
                    function onTrackChanged() { seekArea.dragPlayer = null }
                  }
                  Connections {
                    target: popup
                    function onActiveMediaPlayerChanged() { seekArea.dragPlayer = null }
                  }
                  onPressed: mouse => {
                    dragPlayer = popup.activeMediaPlayer
                    dragFraction = Math.max(0, Math.min(1, mouse.x / width))
                  }
                  onPositionChanged: mouse => {
                    if (pressed)
                      dragFraction = Math.max(0, Math.min(1, mouse.x / width))
                  }
                  onReleased: {
                    if (dragPlayer && dragPlayer === popup.activeMediaPlayer)
                      popup.seekMediaPlayer(dragPlayer, dragFraction)
                    dragPlayer = null
                  }
                  onCanceled: dragPlayer = null
                }
              }

              Label {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                text: popup.activeMediaPlayer ? popup.formatMediaTime(seekArea.previewing ? seekArea.dragFraction * popup.activeMediaPlayer.length
                  : popup.activeMediaPlayer.position) : ""
                color: "#DDE7F4"
                font.pixelSize: 10
              }
              Label {
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                text: popup.activeMediaPlayer ? popup.formatMediaTime(popup.activeMediaPlayer.length) : ""
                color: "#DDE7F4"
                font.pixelSize: 10
              }
            }

            Row {
              id: transport
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.rightMargin: 12
              anchors.bottomMargin: mediaSection.inlineTransport ? parent.height - 64
                : mediaSection.narrow && mediaTimeline.visible ? 48 : 9
              spacing: 4

              TransportAction {
                width: 36
                height: 36
                iconName: "skip-back"
                text: "Previous track"
                iconColor: "white"
                overArtwork: true
                enabled: popup.activeMediaPlayer && popup.activeMediaPlayer.canGoPrevious
                onInvoke: player => player.previous()
              }
              TransportAction {
                objectName: "playPause"
                width: 40
                height: 40
                iconName: popup.activeMediaPlayer && popup.activeMediaPlayer.isPlaying ? "pause" : "play"
                text: popup.activeMediaPlayer && popup.activeMediaPlayer.isPlaying ? "Pause" : "Play"
                iconColor: "#1A2431"
                highlighted: true
                enabled: popup.activeMediaPlayer && (popup.activeMediaPlayer.canTogglePlaying
                  || popup.activeMediaPlayer.isPlaying && popup.activeMediaPlayer.canPause
                  || !popup.activeMediaPlayer.isPlaying && popup.activeMediaPlayer.canPlay)
                onInvoke: player => popup.toggleMediaPlayback(player)
              }
              TransportAction {
                width: 36
                height: 36
                iconName: "skip-forward"
                text: "Next track"
                iconColor: "white"
                overArtwork: true
                enabled: popup.activeMediaPlayer && popup.activeMediaPlayer.canGoNext
                onInvoke: player => player.next()
              }
            }
          }

          Flickable {
            id: inactivePlayersStrip
            x: 12
            y: mediaSection.cardHeight + 8
            width: parent.width - 24
            height: 44
            visible: popup.inactiveMediaPlayers.length > 0
            clip: true
            contentWidth: inactivePlayersRow.implicitWidth
            contentHeight: height
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick

            Row {
              id: inactivePlayersRow
              height: parent.height
              spacing: 6

              Repeater {
                model: popup.inactiveMediaPlayers

                Controls.AbstractButton {
                  id: inactivePlayerButton
                  required property var modelData
                  width: Math.min(268, popup.inactiveMediaPlayers.length === 1 ? inactivePlayersStrip.width
                    : Math.max(154, (inactivePlayersStrip.width - 6) / 2))
                  height: 44
                  hoverEnabled: true
                  focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
                  Accessible.name: (modelData.isPlaying ? "Control " : "Play on ") + modelData.identity
                    + (modelData.trackTitle ? " · " + modelData.trackTitle : "")
                  onActiveFocusChanged: if (activeFocus && !inactivePlayersStrip.moving) {
                    const view = inactivePlayersStrip
                    if (x < view.contentX) view.contentX = x
                    else if (x + width > view.contentX + view.width) view.contentX = x + width - view.width
                  }
                  onClicked: popup.activateMediaPlayer(modelData)

                  background: Rectangle {
                    radius: 22
                    border.width: inactivePlayerButton.visualFocus ? Design.stroke.focus : 0
                    border.color: popup.controller.controlActiveIcon
                    color: inactivePlayerButton.hovered || inactivePlayerButton.down
                      ? popup.controller.controlBackground : "transparent"
                  }

                  contentItem: Row {
                    spacing: 6
                    anchors.centerIn: parent

                    Rectangle {
                      width: 36
                      height: 36
                      radius: 18
                      anchors.verticalCenter: parent.verticalCenter
                      color: popup.controller.controlBackground

                      Image {
                        id: inactiveArt
                        anchors.fill: parent
                        source: popup.visible ? inactivePlayerButton.modelData.trackArtUrl || "" : ""
                        sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
                        cache: false
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        visible: status === Image.Ready
                        layer.enabled: GraphicsInfo.api !== GraphicsInfo.Software
                        layer.effect: OpacityMask {
                          maskSource: Rectangle {
                            width: inactiveArt.width
                            height: inactiveArt.height
                            radius: width / 2
                          }
                        }
                      }

                      LucideIcon {
                        anchors.centerIn: parent
                        width: 15
                        height: 15
                        visible: !inactiveArt.visible
                        source: popup.controller.icon("disc")
                        color: popup.controller.controlSecondaryText
                      }
                    }

                    Column {
                      width: inactivePlayerButton.width - 54
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: 1

                      Label {
                        width: parent.width
                        text: inactivePlayerButton.modelData.trackTitle || "No track information"
                        color: popup.controller.controlPrimaryText
                        font.pixelSize: 11
                      }
                      Label {
                        width: parent.width
                        text: (inactivePlayerButton.modelData.isPlaying ? "Control " : "Play on ") + inactivePlayerButton.modelData.identity
                        font.pixelSize: 10
                      }
                    }
                  }
                }
              }
            }
          }
        }

      }
    }
  }
}

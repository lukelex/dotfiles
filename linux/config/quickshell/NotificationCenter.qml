pragma ComponentBehavior: Bound

import Quickshell
import QtQuick
import "DesignTokens.js" as Design
import QtQml
import QtQuick.Controls.Basic as Controls

PinnableCenter {
  id: popup

  reducedMotion: service.reduceMotion
  readonly property bool closePending: closing
  onPreparing: popup.activationReturn = null
  onDismissing: {
    popup.activationReturn = null
    popup.restoreAfterOpen = null
    popup.overflowRequested = false
    headerMenu.close()
    popup.muteRequested = false
    muteMenu.close()
  }
  onFocused: {
    if (popup.muteRequested) {
      popup.muteRequested = false
      muteMenu.open()
    }
    Qt.callLater(popup.restoreActivationPosition)
    if (popup.overflowRequested) {
      popup.overflowRequested = false
      headerMenu.open()
    }
  }

  required property var service

  readonly property real height: Math.min(548, panel.screen.height - panel.height - 24,
    2 * Design.panel.padding + notificationHeader.height + stack.spacing
    + (modes.visible ? modes.height + stack.spacing : 0)
    + (undoBanner.visible ? undoBanner.height + stack.spacing : 0)
    + Math.max(Design.settings.control, emptyState.visible ? emptyState.implicitHeight : historyView.contentHeight,
      headerMenu.visible || muteMenu.visible ? 360 : 0))
  readonly property real width: Math.min(Design.panel.width, panel.screen.width - Design.panel.gap * 2)
  property var activationReturn: null
  property var restoreAfterOpen: null
  readonly property bool compactHeader: width < 352
  property bool overflowRequested: false
  property bool muteRequested: false
  property string senderKey: ""
  property string senderName: ""
  readonly property var mutes: service.temporaryMutes ?? []

  function openSender(name, key) {
    popup.senderKey = key
    popup.senderName = name
    popup.muteRequested = true
    popup.requestOpen(true)
    if (popup.pinVisible) {
      popup.muteRequested = false
      muteMenu.open()
    }
  }

  component SenderButton: HeaderIconButton {
    required property var notification
    readonly property string sender: notification ? popup.service.appKey(notification) : ""
    text: "…"
    active: popup.mutes.some(entry => entry.key === sender)
    description: "Mute or configure " + (notification?.appName ?? "")
    onClicked: if (notification) popup.openSender(notification.appName, sender)
  }

  function activateFromCenter(id, actionIndex = null) {
    if (popup.service.activationPendingId !== null)
      return
    const entry = popup.readingEntries().find(entry => entry.id === id)
    const position = { id: id, contentY: historyView.contentY, expandedGroupKey: popup.expandedGroupKey,
      offset: entry ? entry.y - historyView.contentY : null }
    popup.requestClose(true)
    popup.activationReturn = position
    if (actionIndex === null)
      popup.service.activateRecord(id)
    else
      popup.service.invokeAction(id, actionIndex)
    popup.checkActivationReturn()
  }

  function checkActivationReturn() {
    const position = popup.activationReturn
    if (!position)
      return
    const failed = popup.service.activationErrorId === position.id && popup.service.activationError !== ""
    if (!failed && popup.service.activationPendingId === position.id)
      return
    popup.activationReturn = null
    if (failed && popup.service.history.some(record => record.id === position.id)) {
      popup.restoreAfterOpen = position
      popup.requestOpen(true)
    }
  }

  function restoreActivationPosition() {
    const position = popup.restoreAfterOpen
    if (!position || !popup.visible)
      return
    popup.restoreAfterOpen = null
    popup.expandedGroupKey = position.expandedGroupKey
    const index = service.historyGroups.findIndex(group => group.records.some(record => record.id === position.id))
    historyView.forceLayout()
    if (index >= 0)
      historyView.positionViewAtIndex(index, ListView.Beginning)
    else
      historyView.contentY = position.contentY
    popup.readingAnchor = position.offset === null ? null : { id: position.id, offset: position.offset }
    popup.restoreReadingPosition()
    anchorRelease.restart()
  }

  function clearAll() {
    if (clearAllAnimation.running || groupDismissTimer.running || popup.service.history.length === 0)
      return
    popup.clearingRecords = popup.service.history.slice()
    popup.startClearAllDismissals()
    clearAllAnimation.start()
  }

  function openOverflow() {
    popup.overflowRequested = true
    popup.requestOpen(true)
    if (popup.pinVisible) {
      popup.overflowRequested = false
      headerMenu.open()
    }
  }

  component HeaderIconButton: NotificationButton {
    id: button

    property color idleColor: popup.controller.controlPrimaryText
    property color activeColor: popup.controller.controlActiveIcon
    property bool active: false
    property bool destructive: false
    controller: popup.controller
    keyboardEnabled: popup.pinned
    iconSize: Design.icon.header
    foregroundColor: button.active || (button.destructive && button.hovered) ? button.activeColor : button.idleColor
    height: Design.panel.headerHeight
    width: Design.panel.headerHeight

    background: Rectangle {
      color: Design.actionFill(popup.controller, button.active, button.hovered, button.down, "transparent")
      radius: button.iconName === "settings" ? Design.radius.control : Design.radius.menu
      border.width: button.activeFocus ? Design.stroke.focus : 0
      border.color: popup.controller.controlActiveIcon
    }
  }

  component DismissButton: NotificationButton {
    id: button

    property string label: ""
    controller: popup.controller
    text: label
    iconName: label ? "" : "x"
    keyboardEnabled: popup.pinned
  }

  component NotificationCard: Item {
    id: card

    required property var controller
    required property var record
    required property var service

    readonly property bool isLive: { void service.liveRevision; return Boolean(service.live[record.id]) }
    readonly property var iconColors: Design.notificationColors(card.controller, card.record)
    readonly property var icon: service.iconFor(card.record)
    readonly property string body: service.displayBody(card.record)
    readonly property bool unread: service.unreadIds.has(record.id)
    readonly property real contentHeight: textColumn.height + 24

    property bool dismissing: false
    property bool expanded: false
    property bool copied: false
    readonly property bool canExpand: expanded || summaryLabel.truncated || bodyLabel.truncated
    property bool groupDismissing: false
    property int groupDismissDelay: 0
    property real groupDismissOffset: 0

    transform: Translate { x: card.groupDismissOffset }
    width: parent.width
    height: card.contentHeight

    Behavior on height {
      NumberAnimation { duration: popup.reducedMotion ? 0 : 180; easing.type: Easing.OutCubic }
    }

    Behavior on y {
      enabled: !card.dismissing && !card.groupDismissing

      YAnimator {
        duration: popup.reducedMotion ? 0 : 180
        easing.type: Easing.OutCubic
      }
    }

    // Declared first so the buttons inside the surface keep their clicks.
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton
      cursorShape: card.canExpand || card.unread ? Qt.PointingHandCursor : Qt.ArrowCursor
      hoverEnabled: true
      onClicked: mouse => {
        if (mouse.button === Qt.RightButton)
          card.startDismiss()
        else {
          card.service.markRead(card.record.id)
          if (card.canExpand) card.expanded = !card.expanded
        }
      }
    }

    Item {
      id: surface

      clip: true
      height: parent.height
      width: parent.width

      Rectangle {
        anchors.fill: parent
        border.color: card.controller.controlSurfaceBorder
        border.width: 1
        color: card.controller.controlSurface
        radius: 18
      }

      Rectangle {
        id: urgentBreath

        anchors.fill: parent
        color: Qt.rgba(card.controller.urgent.r, card.controller.urgent.g, card.controller.urgent.b, 0.12)
        opacity: 0.18
        radius: 18
        visible: card.isLive && Design.criticalNotice(card.record)

        SequentialAnimation {
          loops: 1
          running: popup.visible && urgentBreath.visible && !popup.reducedMotion

          NumberAnimation {
            target: urgentBreath
            property: "opacity"
            from: 0.18
            to: 0.85
            duration: 180
            easing.type: Easing.InOutSine
          }
          NumberAnimation {
            target: urgentBreath
            property: "opacity"
            from: 0.85
            to: 0.18
            duration: 420
            easing.type: Easing.InOutSine
          }
        }
      }

      Column {
        id: textColumn

        anchors {
          left: parent.left
          leftMargin: 64
          right: parent.right
          rightMargin: 14
          top: parent.top
          topMargin: 12
        }
        spacing: 3

        Row {
          readonly property real metadataWidth: width - dismissButton.width - copyButton.width
            - senderButton.width - spacing * 3
          height: Math.max(dismissButton.height, appLabel.height)
          spacing: 6
          width: parent.width

          Text {
            id: appLabel
            anchors.verticalCenter: parent.verticalCenter
            color: card.controller.controlSecondaryText
            elide: Text.ElideRight
            font.family: card.controller.fontFamily
            font.pixelSize: Design.typography.caption
            text: card.record.appName
            textFormat: Text.PlainText
            width: Math.max(0, parent.metadataWidth - (timeLabel.visible ? timeLabel.width + parent.spacing : 0))
            activeFocusOnTab: popup.pinned && truncated
            HoverHandler { id: appHover }
            NotificationHint {
              controller: card.controller
              visible: appLabel.truncated && (appHover.hovered || appLabel.activeFocus)
              text: appLabel.text
            }
          }

          Text {
            id: timeLabel
            visible: parent.metadataWidth >= Math.min(appLabel.implicitWidth, 64) + width + parent.spacing

            anchors.baseline: appLabel.baseline
            color: card.controller.controlSecondaryText
            font.family: card.controller.fontFamily
            font.pixelSize: 10
            text: popup.service.timeAgo(card.record)
            width: Math.ceil(implicitWidth)
            horizontalAlignment: Text.AlignRight
            Accessible.name: popup.service.exactTime(card.record)
            HoverHandler { id: timeHover }
            NotificationHint {
              controller: card.controller
              maximumWidth: Math.min(300, popup.width - 32)
              text: timeLabel.Accessible.name
              visible: timeHover.hovered || timeLabel.activeFocus
            }
          }

          SenderButton { id: senderButton; notification: card.record }
          DismissButton {
            id: copyButton
            quiet: true
            iconName: card.copied ? "circle-check" : "copy"
            foregroundColor: card.controller.controlSecondaryText
            description: card.copied ? "Copied" : "Copy notification text"
            onClicked: {
              card.service.markRead(card.record.id)
              Quickshell.clipboardText = card.record.summary + (card.body ? "\n" + card.body : "")
              card.copied = true
              copyFeedback.restart()
            }
          }
          DismissButton {
            id: dismissButton

            anchors.verticalCenter: parent.verticalCenter
            description: "Dismiss notification"
            enabled: !card.dismissing && !card.groupDismissing
            onClicked: card.startDismiss()
          }
        }

        Text {
          id: summaryLabel
          width: parent.width
          font.bold: card.unread
          Accessible.name: (card.unread ? "Unread. " : "") + card.record.appName + ": " + text
          Accessible.description: popup.service.exactTime(card.record)
          color: card.controller.controlPrimaryText
          elide: Text.ElideRight
          font.family: card.controller.fontFamily
          font.pixelSize: Design.typography.body
          text: (Design.criticalNotice(card.record) ? "Critical · " : "") + card.record.summary
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          maximumLineCount: card.expanded ? 2147483647 : 2
        }

        Text {
          id: bodyLabel
          color: card.controller.controlSecondaryText
          elide: Text.ElideRight
          font.family: card.controller.fontFamily
          font.pixelSize: 11
          maximumLineCount: card.expanded ? 2147483647 : 2
          text: card.body
          textFormat: Text.PlainText
          visible: card.body.length > 0
          width: parent.width
          wrapMode: Text.Wrap
        }

        Controls.AbstractButton {
          id: disclosure

          visible: card.canExpand
          enabled: !card.dismissing && !card.groupDismissing
          width: Math.min(parent.width, disclosureLabel.implicitWidth + 34)
          height: Design.panel.headerHeight
          focusPolicy: popup.pinned ? Qt.TabFocus : Qt.NoFocus
          hoverEnabled: true
          Accessible.name: card.expanded ? "Collapse notification text" : "Read full notification"
          Accessible.expanded: card.expanded
          Keys.onReturnPressed: event => { if (!event.isAutoRepeat) clicked() }
          Keys.onEnterPressed: event => { if (!event.isAutoRepeat) clicked() }
          onClicked: {
            card.service.markRead(card.record.id)
            card.expanded = !card.expanded
          }

          background: Rectangle {
            radius: Design.radius.control
            color: Design.actionFill(card.controller, false, disclosure.hovered, disclosure.down, "transparent")
            border.width: disclosure.activeFocus ? Design.stroke.focus : 0
            border.color: card.controller.controlActiveIcon
          }

          contentItem: Item {
            LucideIcon {
              anchors.left: parent.left
              anchors.leftMargin: 4
              anchors.verticalCenter: parent.verticalCenter
              width: 14
              height: 14
              source: card.controller.icon("chevron-right")
              rotation: card.expanded ? 270 : 90
              Behavior on rotation {
                RotationAnimation { duration: popup.reducedMotion ? 0 : 180; direction: RotationAnimation.Shortest; easing.type: Easing.OutCubic }
              }
              color: card.controller.controlSecondaryText
            }

            Text {
              id: disclosureLabel
              anchors.left: parent.left
              anchors.leftMargin: 24
              anchors.right: parent.right
              anchors.rightMargin: 6
              anchors.verticalCenter: parent.verticalCenter
              text: card.expanded ? "Show less" : "Show more"
              elide: Text.ElideRight
              color: card.controller.controlSecondaryText
              font.family: card.controller.fontFamily
              font.pixelSize: 11
            }
          }

          HoverHandler {
            cursorShape: Qt.PointingHandCursor
          }
        }

        Flow {
          width: parent.width
          visible: openButton.visible || notificationActions.count > 0
          spacing: 6
          topPadding: 7

          DismissButton {
            id: openButton
            label: card.service.activationPendingId === card.record.id ? "Opening…" : "Open"
            description: "Open notification in its application"
            visible: card.service.canActivate(card.record)
            enabled: card.service.activationPendingId === null && !card.dismissing
            onClicked: card.activate()
          }

          Repeater {
            id: notificationActions
            model: card.isLive ? card.record.actions : []

            delegate: DismissButton {
              id: actionDelegate

              required property var modelData
              required property int index

              label: modelData.text
              description: modelData.text
              maximumWidth: textColumn.width
              enabled: !card.dismissing && !card.groupDismissing && card.service.activationPendingId === null
              onClicked: {
                const id = card.record.id
                const index = actionDelegate.modelData.sourceIndex
                card.service.markRead(id)
                popup.activateFromCenter(id, index)
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: card.service.activationErrorId === card.record.id && text.length > 0
          text: card.service.activationError
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: card.controller.controlWarningText
          font.family: card.controller.fontFamily
          font.pixelSize: 11
        }
      }

      Rectangle {
        anchors {
          left: parent.left
          leftMargin: 12
          top: parent.top
          topMargin: 12
        }
        color: card.iconColors.background
        height: 40
        radius: 12
        width: 40

        Image {
          anchors.fill: parent
          anchors.margins: 8
          fillMode: Image.PreserveAspectFit
          sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
          source: card.icon.kind === "image" ? card.icon.source : ""
          visible: card.icon.kind === "image"
        }

        NotificationIcon {
          anchors.centerIn: parent
          height: 20
          controller: card.controller
          record: card.record
          icon: card.icon
          colors: card.iconColors
        }
        Controls.AbstractButton {
          id: readButton
          anchors.fill: parent
          visible: card.unread
          enabled: !card.dismissing && !card.groupDismissing
          hoverEnabled: true
          focusPolicy: popup.pinned ? Qt.StrongFocus : Qt.NoFocus
          Accessible.name: "Mark as read: " + card.record.summary
          onClicked: {
            if (visualFocus) copyButton.forceActiveFocus(Qt.TabFocusReason)
            card.service.markRead(card.record.id)
          }
          Keys.onReturnPressed: event => { if (!event.isAutoRepeat) clicked() }
          Keys.onEnterPressed: event => { if (!event.isAutoRepeat) clicked() }
          HoverHandler { cursorShape: Qt.PointingHandCursor }
          NotificationHint {
            controller: card.controller
            visible: readButton.hovered || readButton.visualFocus
            text: "Mark as read"
          }
          background: Rectangle {
            radius: 12
            color: "transparent"
            border.width: readButton.visualFocus ? Design.stroke.focus : 0
            border.color: card.controller.controlActiveIcon
            Rectangle {
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.margins: -3
              width: 12
              height: 12
              radius: 6
              color: card.controller.controlActiveIcon
              border.width: 2
              border.color: card.controller.controlSurface
            }
          }
        }
      }
    }

    function startDismiss() {
      if (card.dismissing)
        return
      card.dismissing = true
      dismissAnim.start()
    }

    // Scrolling a leaving delegate out of the view must not cancel the action.
    function finishDismiss() {
      if (!card.dismissing) return
      card.dismissing = false
      popup.finishCardDismiss(card.record.id)
    }
    Component.onDestruction: finishDismiss()

    function activate() {
      if (card.dismissing || card.groupDismissing || card.service.activationPendingId !== null)
        return
      const id = card.record.id
      card.service.markRead(id)
      popup.activateFromCenter(id)
    }

    Timer {
      id: copyFeedback
      interval: 1500
      onTriggered: card.copied = false
    }

    onGroupDismissingChanged: {
      if (groupDismissing)
        groupDismissAnimation.start()
      else {
        groupDismissAnimation.stop()
        card.groupDismissOffset = 0
        surface.opacity = 1
      }
    }

    SequentialAnimation {
      id: groupDismissAnimation

      PauseAnimation { duration: popup.reducedMotion ? 0 : Math.max(0, card.groupDismissDelay) }
      ParallelAnimation {
        NumberAnimation {
          target: card
          property: "groupDismissOffset"
          to: card.width
          duration: popup.reducedMotion ? 0 : 260
          easing.type: Easing.InCubic
        }
        OpacityAnimator {
          target: surface
          to: 0
          duration: popup.reducedMotion ? 0 : 200
          easing.type: Easing.OutCubic
        }
      }
    }

    ParallelAnimation {
      id: dismissAnim

      XAnimator {
        target: surface
        to: card.width
        duration: popup.reducedMotion ? 0 : 260
        easing.type: Easing.InCubic
      }
      OpacityAnimator {
        target: surface
        to: 0
        duration: popup.reducedMotion ? 0 : 200
        easing.type: Easing.OutCubic
      }
      onStopped: card.finishDismiss()
    }
  }

  component NotificationGroup: Item {
    id: notificationGroup

    required property var controller
    required property var group
    required property var service

    property var records: group.records
    property bool grouped: records.length > 1
    readonly property bool expanded: popup.expandedGroupKey === group.key
    property real revealProgress: expanded ? 1 : 0
    property bool dismissing: false
    property real headerDismissOffset: 0

    ListModel {
      id: recordModel

      dynamicRoles: true
    }

    clip: true
    // Give ListView a nonzero estimate until the column's first layout pass.
    height: grouped ? groupHeader.height + (cardList.height + 8) * revealProgress : cardList.height || 78
    width: parent.width

    Behavior on revealProgress {
      NumberAnimation { duration: popup.reducedMotion ? 0 : 180; easing.type: Easing.OutCubic }
    }

    property bool initialized: false
    Component.onCompleted: {
      initialized = true
      syncRecords(records)
    }
    onRecordsChanged: if (initialized) syncRecords(records)

    function syncRecords(records) {
      if (notificationGroup.dismissing && !groupDismissTimer.running) {
        notificationGroup.dismissing = false
        notificationGroup.headerDismissOffset = 0
        groupHeader.opacity = 1
      }
      // Decide before insertion so even the first row of a collapsed group stays cheap.
      notificationGroup.grouped = records.length > 1
      popup.reconcileModel(recordModel, records, "notification", "id")
    }

    function readingEntries() {
      const entries = []
      for (let index = 0; index < recordModel.count; index++) {
        const item = notificationGroup.grouped && !notificationGroup.expanded
          ? notificationGroup : historyCards.itemAt(index)
        if (item)
          entries.push({ id: recordModel.get(index).notification.id,
            y: item.mapToItem(historyView.contentItem, 0, 0).y, height: item.height })
      }
      return entries
    }

    ParallelAnimation {
      id: headerDismissAnimation

      NumberAnimation {
        target: notificationGroup
        property: "headerDismissOffset"
        to: notificationGroup.width
        duration: popup.reducedMotion ? 0 : 260
        easing.type: Easing.InCubic
      }
      OpacityAnimator {
        target: groupHeader
        to: 0
        duration: popup.reducedMotion ? 0 : 200
        easing.type: Easing.OutCubic
      }
    }

    function startClearAllDismiss() {
      clearAllDismissAnimation.start()
    }

    OpacityAnimator {
      id: clearAllDismissAnimation

      target: notificationGroup
      to: 0
      duration: popup.reducedMotion ? 0 : 200
      easing.type: Easing.OutCubic
    }

    Loader {
      id: groupHeader
      active: notificationGroup.grouped
      width: parent.width
      sourceComponent: notificationGroup.headerContent
      transform: Translate { x: notificationGroup.headerDismissOffset }
    }

    readonly property Component headerContent: Item {
      id: header
      readonly property var latest: notificationGroup.records[0] ?? null
      readonly property int unread: notificationGroup.records.filter(record => notificationGroup.service.unreadIds.has(record.id)).length
      readonly property var iconColors: Design.notificationColors(notificationGroup.controller, header.latest)
      readonly property var icon: latest ? notificationGroup.service.iconFor(latest) : ({ kind: "lucide", source: "bell" })

      enabled: !notificationGroup.dismissing
      activeFocusOnTab: popup.pinned && enabled
      Accessible.role: Accessible.Button
      Accessible.name: (header.latest ? header.latest.appName : "") + "; "
        + (unread ? unread + " unread; " : "")
        + notificationGroup.records.length + " notifications; " + (notificationGroup.expanded ? "collapse" : "expand")
      Accessible.expanded: notificationGroup.expanded
      Accessible.description: (Design.criticalNotice(header.latest) ? "Critical. " : "")
        + groupSummary.text + "; " + groupStatus.timestamp
      Accessible.onPressAction: notificationGroup.toggleExpanded()
      Keys.onSpacePressed: event => { if (!event.isAutoRepeat) notificationGroup.toggleExpanded() }
      Keys.onReturnPressed: event => { if (!event.isAutoRepeat) notificationGroup.toggleExpanded() }
      Keys.onEnterPressed: event => { if (!event.isAutoRepeat) notificationGroup.toggleExpanded() }
      implicitHeight: Math.max(78, groupText.implicitHeight + 24)

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
          if (mouse.button === Qt.RightButton)
            notificationGroup.dismissGroup()
          else
            notificationGroup.toggleExpanded()
        }
        z: -1
      }

      Rectangle {
        anchors.fill: parent
        border.color: header.activeFocus ? notificationGroup.controller.controlActiveIcon : notificationGroup.controller.controlSurfaceBorder
        border.width: header.activeFocus ? Design.stroke.focus : Design.stroke.outline
        color: notificationGroup.controller.controlSurface
        radius: 16
      }

      Rectangle {
        anchors {
          left: parent.left
          leftMargin: 10
          verticalCenter: parent.verticalCenter
        }
        color: header.iconColors.background
        height: 36
        radius: 10
        width: 36

        Image {
          anchors.fill: parent
          anchors.margins: 7
          fillMode: Image.PreserveAspectFit
          sourceSize: Qt.size(Math.ceil(width * Screen.devicePixelRatio), Math.ceil(height * Screen.devicePixelRatio))
          source: header.icon.kind === "image" ? header.icon.source : ""
          visible: header.icon.kind === "image"
        }

        NotificationIcon {
          anchors.centerIn: parent
          height: 18
          controller: notificationGroup.controller
          record: header.latest
          icon: header.icon
          colors: header.iconColors
        }
        Rectangle {
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.margins: -6
          height: 18
          width: Math.max(height, countLabel.implicitWidth + 8)
          radius: height / 2
          color: notificationGroup.controller.controlBackground
          border.color: notificationGroup.controller.controlSurfaceBorder
          Text {
            id: countLabel
            anchors.centerIn: parent
            color: notificationGroup.controller.controlPrimaryText
            font.family: notificationGroup.controller.fontFamily
            font.pixelSize: 10
            text: notificationGroup.records.length
          }
        }
      }

      Column {
        id: groupText
        anchors {
          left: parent.left
          leftMargin: 58
          right: groupSender.left
          rightMargin: 10
          verticalCenter: parent.verticalCenter
        }
        spacing: 2

        HoverHandler { id: groupHover }
        NotificationHint {
          objectName: "groupPreviewHint"
          controller: notificationGroup.controller
          maximumWidth: Math.min(296, popup.width - 32)
          visible: (groupHover.hovered || header.activeFocus) && text !== ""
          text: [groupApp.truncated ? groupApp.text : "", groupSummary.truncated ? groupSummary.text : "",
            groupTimeHover.hovered || header.activeFocus ? groupStatus.timestamp : ""]
            .filter(Boolean).join("\n")
        }
        Text {
          id: groupApp
          color: notificationGroup.controller.controlSecondaryText
          elide: Text.ElideRight
          font.family: notificationGroup.controller.fontFamily
          font.pixelSize: 10
          text: header.latest ? header.latest.appName : ""
          textFormat: Text.PlainText
          width: parent.width
        }

        Text {
          id: groupSummary
          color: notificationGroup.controller.controlPrimaryText
          elide: Text.ElideRight
          wrapMode: Text.Wrap
          maximumLineCount: 2
          font.family: notificationGroup.controller.fontFamily
          font.pixelSize: 12
          font.bold: true
          text: header.latest ? (header.latest.summary || notificationGroup.service.displayBody(header.latest)) : ""
          textFormat: Text.PlainText
          width: parent.width
        }

        Text {
          id: groupStatus
          readonly property string timestamp: popup.service.exactTime(header.latest)
          HoverHandler { id: groupTimeHover }
          color: notificationGroup.controller.controlSecondaryText
          font.family: notificationGroup.controller.fontFamily
          font.pixelSize: 10
          width: parent.width
          elide: Text.ElideRight
          wrapMode: Text.Wrap
          maximumLineCount: 2
          textFormat: Text.PlainText
          text: (Design.criticalNotice(header.latest) ? "Critical · " : "")
            + (header.unread ? header.unread + " unread · " : "")
            + popup.service.timeAgo(header.latest)
          Accessible.ignored: true
        }
      }

      SenderButton {
        id: groupSender
        notification: header.latest
        anchors.right: clearGroupButton.left
        anchors.verticalCenter: parent.verticalCenter
      }
      DismissButton {
        id: clearGroupButton

        anchors {
          right: expandIcon.left
          rightMargin: 6
          verticalCenter: parent.verticalCenter
        }
        description: "Dismiss group"
        enabled: !notificationGroup.dismissing
        onClicked: notificationGroup.dismissGroup()
      }

      LucideIcon {
        id: expandIcon

        anchors {
          right: parent.right
          rightMargin: 14
          verticalCenter: parent.verticalCenter
        }
        color: notificationGroup.controller.controlSecondaryText
        height: 16
        source: notificationGroup.controller.icon("chevron-right")
        rotation: notificationGroup.expanded ? 90 : 0
        Behavior on rotation {
          RotationAnimation { duration: popup.reducedMotion ? 0 : 180; direction: RotationAnimation.Shortest; easing.type: Easing.OutCubic }
        }
        width: 16
      }
    }

    Column {
      id: cardList

      enabled: !notificationGroup.dismissing
      spacing: 10
      width: parent.width - x
      x: notificationGroup.grouped ? 12 : 0
      y: notificationGroup.grouped ? groupHeader.height + 8 : 0

      Repeater {
        id: historyCards
        model: !notificationGroup.grouped || notificationGroup.expanded
          || notificationGroup.revealProgress > 0 || keepDismissal.running ? recordModel : null

        delegate: NotificationCard {
          id: historyCard

          required property int index
          required property var notification

          controller: notificationGroup.controller
          groupDismissing: notificationGroup.dismissing
          groupDismissDelay: 60 + Math.min(140, Math.max(0, historyCard.index) * 35)
          groupDismissOffset: 0
          opacity: !notificationGroup.grouped || notificationGroup.expanded ? 1 : 0
          record: notification
          Component.onCompleted: expanded = popup.expandedText.has(record.id)
          onExpandedChanged: {
            if (expanded) popup.expandedText.add(record.id)
            else popup.expandedText.delete(record.id)
          }
          onDismissingChanged: if (dismissing && !popup.reducedMotion) keepDismissal.restart()
          service: notificationGroup.service
          width: cardList.width

          Behavior on opacity {
            SequentialAnimation {
              PauseAnimation { duration: notificationGroup.expanded && !popup.reducedMotion ? Math.min(140, Math.max(0, historyCard.index) * 35) : 0 }
              NumberAnimation { duration: popup.reducedMotion ? 0 : 160; easing.type: Easing.OutCubic }
            }
          }

        }
      }
    }

    // An individual card may still be leaving when its group finishes collapsing.
    Timer { id: keepDismissal; interval: 300 }

    function dismissGroup() {
      if (notificationGroup.dismissing)
        return
      notificationGroup.dismissing = true
      headerDismissAnimation.start()
      popup.queueGroupDismiss(notificationGroup.recordsForDismissal())
    }

    function toggleExpanded() {
      if (!notificationGroup.grouped)
        return
      popup.expandedGroupKey = notificationGroup.expanded ? "" : notificationGroup.group.key
    }

    function recordsForDismissal() {
      const currentRecords = []
      for (let index = 0; index < recordModel.count; index++)
        currentRecords.push(recordModel.get(index).notification)
      return currentRecords
    }

  }

  property string expandedGroupKey: ""
  property var expandedText: new Set()
  property var clearingRecords: []
  property var groupDismissRecords: []
  property var readingAnchor: null

  function finishCardDismiss(id) {
    // A fresh closure keeps concurrent dismissals distinct across delegate teardown.
    Qt.callLater(() => popup.service.dismissRecord(id))
  }

  function queueGroupDismiss(records) {
    popup.groupDismissRecords = popup.groupDismissRecords.concat(records)
    groupDismissTimer.restart()
  }

  // Owned by the panel so closing it cannot cancel an accepted dismissal.
  Timer {
    id: groupDismissTimer
    interval: popup.reducedMotion ? 0 : 480
    onTriggered: {
      const records = popup.groupDismissRecords
      popup.groupDismissRecords = []
      popup.service.dismissRecords(records)
      popup.syncHistory()
    }
  }

  ListModel {
    id: centerModel
    dynamicRoles: true
    onCountChanged: if (!count) popup.displayedGroups = []
  }

  // Dynamic ListModel roles copy JS objects. Keep the original snapshots only
  // while displayed so a same-ID replacement is distinguishable from a survivor.
  property var displayedGroups: []
  readonly property double localMidnight: new Date(service.now).setHours(0, 0, 0, 0)
  onLocalMidnightChanged: if (popup.visible) Qt.callLater(popup.syncHistory)

  function historyPeriod(seconds, midnight) {
    const time = seconds * 1000
    if (time >= midnight) return "Today"
    const yesterday = new Date(midnight)
    yesterday.setDate(yesterday.getDate() - 1)
    return time >= yesterday.getTime() ? "Yesterday" : "Earlier"
  }

  function reconcileModel(model, values, role, key, previousGroups = null) {
    const rows = previousGroups?.slice()
    let surviving = null
    for (let index = 0; index < values.length; index++) {
      let existing = index
      while (existing < model.count && (rows ? rows[existing] : model.get(existing)[role])[key] !== values[index][key])
        existing++
      if (existing === model.count) {
        const row = {}
        row[role] = values[index]
        model.insert(index, row)
        if (rows) rows.splice(index, 0, values[index])
      } else {
        // A dismissal is a gap, not a move of every row that follows it.
        if (rows && existing > index) {
          if (!surviving)
            surviving = new Set(values.map(value => value[key]))
          let gap = 0
          while (index + gap < existing && !surviving.has(rows[index + gap][key]))
            gap++
          if (gap) {
            model.remove(index, gap)
            rows.splice(index, gap)
            existing -= gap
          }
        }
        if (existing !== index) {
          model.move(existing, index, 1)
          if (rows) rows.splice(index, 0, rows.splice(existing, 1)[0])
        }
        if (rows) {
          const before = rows[index].records
          const after = values[index].records
          if (before.length === after.length && after.every((record, i) => record === before[i]))
            continue
        }
        model.setProperty(index, role, values[index])
      }
    }
    if (model.count > values.length)
      model.remove(values.length, model.count - values.length)
  }

  function groupAt(index: int): NotificationGroup {
    return historyView.itemAtIndex(index) as NotificationGroup
  }

  function readingEntries() {
    let entries = []
    for (let index = 0; index < historyView.count; index++) {
      const group = popup.groupAt(index)
      if (group)
        entries = entries.concat(group.readingEntries())
    }
    return entries
  }

  function syncHistory() {
    if (!popup.visible || clearAllAnimation.running || groupDismissTimer.running)
      return
    const groups = service.historyGroups
    const survivingIds = new Set()
    for (const group of groups) {
      for (const record of group.records)
        survivingIds.add(record.id)
    }
    for (const id of popup.expandedText) {
      if (!survivingIds.has(id)) popup.expandedText.delete(id)
    }
    const entries = popup.readingEntries().filter(entry => survivingIds.has(entry.id))
    const anchor = entries.find(entry => entry.y + entry.height > historyView.contentY)
      || entries[entries.length - 1]
    if (!popup.readingAnchor || !survivingIds.has(popup.readingAnchor.id))
      popup.readingAnchor = anchor ? { id: anchor.id, offset: anchor.y - historyView.contentY } : null

    if (popup.expandedGroupKey) {
      const previous = popup.displayedGroups.find(group => group.key === popup.expandedGroupKey)
      if (previous) {
        const members = new Set(previous.records.map(record => record.id))
        const next = groups.find(group => group.records.some(record => members.has(record.id)))
        popup.expandedGroupKey = next ? next.key : ""
      }
    }
    popup.reconcileModel(centerModel, groups, "historyGroup", "key", popup.displayedGroups)
    // Section headers do not consume model indices or split cross-midnight groups.
    for (let i = 0; i < groups.length; i++) {
      const period = popup.historyPeriod(groups[i].records[0].time, popup.localMidnight)
      if (centerModel.get(i).period !== period)
        centerModel.setProperty(i, "period", period)
    }
    popup.displayedGroups = groups
    historyView.forceLayout()
    Qt.callLater(popup.restoreReadingPosition)
    anchorRelease.restart()
  }

  function restoreReadingPosition() {
    if (!popup.readingAnchor || historyView.moving)
      return
    const entry = popup.readingEntries().find(entry => entry.id === popup.readingAnchor.id)
    if (entry) {
      // ListView's origin shifts when rows above the viewport change height.
      const origin = historyView.originY
      historyView.contentY = Math.max(origin, Math.min(entry.y - popup.readingAnchor.offset,
        origin + historyView.contentHeight - historyView.height))
    }
  }

  function startClearAllDismissals() {
    for (let index = 0; index < historyView.count; index++) {
      const group = popup.groupAt(index)
      if (group)
        group.startClearAllDismiss()
    }
  }

  // Keep the same card in place through height animations, but never fight scrolling.
  Timer {
    id: anchorRelease
    interval: 220
    onTriggered: {
      popup.restoreReadingPosition()
      popup.readingAnchor = null
    }
  }

  Connections {
    target: popup.service
    function onHistoryGroupsChanged() { popup.syncHistory() }
    function onActivationErrorChanged() { Qt.callLater(popup.checkActivationReturn) }
    function onActivationPendingIdChanged() { Qt.callLater(popup.checkActivationReturn) }
  }

  ParallelAnimation {
    id: clearAllAnimation

    NumberAnimation {
      target: clearAllTranslate
      property: "x"
      to: popup.width
      duration: popup.reducedMotion ? 0 : 260
      easing.type: Easing.InCubic
    }
    onFinished: {
      popup.service.clearHistoryWithUndo(popup.clearingRecords)
      popup.clearingRecords = []
      popup.expandedGroupKey = ""
      clearAllTranslate.x = 0
      // All rendered rows belong to the snapshot; newer arrivals were deferred.
      centerModel.clear()
      Qt.callLater(popup.syncHistory)
    }
  }

  onVisibleChanged: {
    if (popup.visible) {
      popup.syncHistory()
    } else {
      popup.readingAnchor = null
      anchorRelease.stop()
      centerModel.clear()
      popup.expandedText.clear()
      popup.expandedGroupKey = ""
    }
  }

  component CenterMenu: Controls.Menu {
    id: menu
    required property var host
    x: Math.max(0, host.width - width - Design.panel.padding)
    y: Design.panel.padding + 40
    width: Math.min(280, host.width - Design.panel.padding * 2)
    height: Math.min(implicitHeight, host.height - y - Design.panel.padding)
    padding: 6
    background: Rectangle {
      color: menu.host.controller.controlSurface
      border.color: menu.host.controller.controlSurfaceBorder
      radius: 10
    }
    delegate: Controls.MenuItem {
      id: menuItem
      implicitHeight: Math.max(36, contentItem.implicitHeight + 16)
      contentItem: Text {
        text: menuItem.text
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        color: menuItem.enabled ? menu.host.controller.controlPrimaryText : menu.host.controller.controlSecondaryText
        font.family: menu.host.controller.fontFamily
        font.pixelSize: 12
      }
      background: Rectangle {
        radius: 7
        color: menuItem.highlighted ? menu.host.controller.controlHover : "transparent"
        border.width: menuItem.activeFocus ? Design.stroke.focus : 0
        border.color: menu.host.controller.controlActiveIcon
      }
    }
  }

  FocusScope {
    parent: popup.surface.contentItem
    width: popup.width
    height: popup.height
    focus: popup.pinned
    Keys.onEscapePressed: popup.requestClose()

    CenterMenu {
      id: muteMenu
      host: popup
      Controls.Action { text: popup.senderName; enabled: false }
      Controls.Action { text: "Mute for 15 minutes"; onTriggered: popup.service.muteApplication(popup.senderKey, 15) }
      Controls.Action { text: "Mute for 30 minutes"; onTriggered: popup.service.muteApplication(popup.senderKey, 30) }
      Controls.Action { text: "Mute for 1 hour"; onTriggered: popup.service.muteApplication(popup.senderKey, 60) }
      Controls.Action { text: "Mute for 4 hours"; onTriggered: popup.service.muteApplication(popup.senderKey, 240) }
      Controls.Action { text: "Mute until tomorrow"; onTriggered: popup.service.muteApplication(popup.senderKey, -1) }
      Controls.Action {
        text: "Unmute now"
        enabled: popup.mutes.some(entry => entry.key === popup.senderKey)
        onTriggered: popup.service.muteApplication(popup.senderKey, 0)
      }
      Controls.Action {
        text: "App notification settings"
        onTriggered: popup.controller.openSystemSettings(popup.panel.screen, "notifications", "app:" + popup.senderKey)
      }
    }
    CenterMenu {
      id: headerMenu
      host: popup
      Controls.Action {
        text: popup.controller.doNotDisturb ? "Turn off Do Not Disturb" : "Turn on Do Not Disturb"
        onTriggered: popup.controller.toggleDoNotDisturb()
      }
      Controls.Action {
        text: popup.service.notificationSoundsMuted ? "Unmute notification sounds" : "Mute notification sounds"
        onTriggered: popup.service.setNotificationSoundsMuted(!popup.service.notificationSoundsMuted)
      }
      Controls.Action {
        text: "Notification settings"
        onTriggered: popup.controller.openSystemSettings(popup.panel.screen, "notifications")
      }
      Controls.Action {
        text: "Clear all notifications"
        enabled: popup.service.history.length > 0 && !clearAllAnimation.running && !groupDismissTimer.running
        onTriggered: popup.clearAll()
      }
    }

    Column {
      id: stack
      anchors {
        fill: parent
        margins: Design.panel.padding
      }
      spacing: 12

      Item {
        id: notificationHeader
        height: Math.max(Design.panel.headerHeight, heading.implicitHeight)
        width: parent.width

        Column {
          id: heading
          anchors.verticalCenter: parent.verticalCenter
          anchors.left: parent.left
          anchors.right: popup.compactHeader ? overflowButton.left : clearButton.visible ? clearButton.left : settingsButton.left
          anchors.rightMargin: 8
          spacing: 2
          Text {
            width: parent.width
            color: popup.controller.controlPrimaryText
            font.family: popup.controller.fontFamily
            font.pixelSize: Design.typography.heading
            font.bold: true
            elide: Text.ElideRight
            text: "Notifications"
          }
          Text {
            width: parent.width
            visible: text !== ""
            color: popup.controller.controlSecondaryText
            font.family: popup.controller.fontFamily
            font.pixelSize: Design.typography.caption
            wrapMode: Text.Wrap
            text: [popup.service.history.length ? popup.service.unreadIds.size + " unread" : "",
              popup.service.dndScheduleStatus, popup.compactHeader && popup.controller.doNotDisturb
                && !popup.service.scheduledDndActive ? "Do not disturb" : "",
              popup.compactHeader && popup.service.notificationSoundsMuted ? "Sounds muted" : ""]
              .filter(Boolean).join(" · ")
          }
        }

        HeaderIconButton {
          id: modeButton
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          iconName: popup.pinned ? "x" : "keyboard"
          description: popup.pinned ? "Close notifications" : "Pin notifications for keyboard interaction"
          onClicked: popup.pinned ? popup.requestClose() : popup.requestOpen(true)
        }

        HeaderIconButton {
          id: overflowButton
          objectName: "notificationOverflow"
          visible: popup.compactHeader
          anchors.right: modeButton.left
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          text: "…"
          description: "More notification controls"
          onClicked: popup.openOverflow()
        }

        HeaderIconButton {
          id: settingsButton
          visible: !popup.compactHeader
          anchors.right: modeButton.left
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          iconName: "settings"
          description: "Notification settings"
          Accessible.role: Accessible.Button
          Accessible.name: description
          onClicked: popup.controller.openSystemSettings(popup.panel.screen, "notifications")
        }

        DismissButton {
          id: clearButton
          anchors.right: settingsButton.left
          anchors.rightMargin: 8
          anchors.verticalCenter: parent.verticalCenter
          label: "Clear all"
          description: "Clear notification history"
          enabled: !clearAllAnimation.running && !groupDismissTimer.running
          onClicked: popup.clearAll()
          visible: !popup.compactHeader && popup.service.history.length > 0
        }
      }

      Row {
        id: modes
        width: parent.width
        spacing: Design.spacing.small
        visible: !popup.compactHeader
        height: Design.settings.control
        QuickAction {
          id: dndButton
          width: (modes.width - modes.spacing) / 2
          height: modes.height
          title: "Do not disturb"
          controller: popup.controller
          activeFocusOnTab: popup.pinned
          active: popup.controller.doNotDisturb
          iconName: popup.controller.doNotDisturb ? "bell-off" : "bell"
          Accessible.description: popup.controller.doNotDisturb
            ? "Do Not Disturb on: " + (popup.service.allowCriticalDuringDnd
              ? "critical alerts may interrupt; " : "popups and sounds muted; ")
              + "notifications still saved. Click to turn off."
            : "Do Not Disturb off: popups enabled; sounds "
              + (popup.service.notificationSoundsMuted ? "muted" : "enabled") + ". Click to turn on."
          onActivated: popup.controller.toggleDoNotDisturb()
        }

        QuickAction {
          id: soundButton
          width: (modes.width - modes.spacing) / 2
          height: modes.height
          title: "Mute sounds"
          controller: popup.controller
          activeFocusOnTab: popup.pinned
          active: popup.service.notificationSoundsMuted
          iconName: popup.service.notificationSoundsMuted ? "volume-x" : "volume-2"
          Accessible.description: popup.service.notificationSoundsMuted
            ? "Notification sounds muted; popups still follow Do Not Disturb. Click to unmute."
            : "Notification sounds enabled, subject to app preferences and Do Not Disturb exceptions. Click to mute sounds only."
          Accessible.name: "Mute notification sounds"
          onActivated: popup.service.setNotificationSoundsMuted(!popup.service.notificationSoundsMuted)
        }
      }

      Item {
        id: undoBanner
        width: parent.width
        visible: popup.service.clearedHistory.length > 0
        height: visible ? Math.max(undoLabel.implicitHeight, undoButton.height) : 0
        Text {
          id: undoLabel
          width: Math.max(1, parent.width - undoButton.width - 12)
          anchors.verticalCenter: parent.verticalCenter
          text: (popup.service.clearedHistory.length === 1 ? "1 notification cleared."
            : popup.service.clearedHistory.length + " notifications cleared.")
            + "\nUndo restores history only. App actions stay unavailable."
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: popup.controller.controlSecondaryText
          font.family: popup.controller.fontFamily
          font.pixelSize: Design.typography.caption
        }
        NotificationButton {
          id: undoButton
          objectName: "undoClear"
          controller: popup.controller
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          keyboardEnabled: popup.pinned
          text: "Undo"
          description: "Undo clear. " + undoLabel.text
          onClicked: popup.service.undoClearHistory()
        }
      }

      Item {
        height: Math.max(0, parent.height - notificationHeader.height - parent.spacing
          - (modes.visible ? modes.height + parent.spacing : 0)
          - (undoBanner.visible ? undoBanner.height + parent.spacing : 0))
        width: parent.width

        ListView {
          id: historyView
          FocusReveal {
            view: historyView
            enabled: popup.pinned
            onScrolled: popup.readingAnchor = null
          }
          anchors.fill: parent
          clip: true
          model: centerModel
          header: Column {
            width: historyView.width - 12
            spacing: 4
            SectionHeading {
              width: parent.width
              visible: popup.mutes.length > 0
              title: "Temporarily muted"
              iconName: "bell-off"
              controller: popup.controller
            }
            Repeater {
              model: popup.mutes
              delegate: NotificationButton {
                required property var modelData
                width: parent.width
                controller: popup.controller
                keyboardEnabled: popup.pinned
                text: modelData.name + " · Muted until " + Qt.formatDateTime(new Date(modelData.until), "ddd HH:mm")
                description: text + ". Change duration or unmute"
                onClicked: popup.openSender(modelData.name, modelData.key)
              }
            }
          }
          section.property: "period"
          section.delegate: Text {
            required property string section
            text: section
            height: implicitHeight + Design.spacing.row
            verticalAlignment: Text.AlignVCenter
            font.family: popup.controller.fontFamily
            font.pixelSize: Design.typography.caption
            font.bold: true
            color: popup.controller.controlSecondaryText
          }
          currentIndex: -1
          spacing: 10
          cacheBuffer: 120
          enabled: !clearAllAnimation.running
          transform: Translate { id: clearAllTranslate }
          boundsBehavior: Flickable.StopAtBounds
          Controls.ScrollBar.vertical: Controls.ScrollBar {
            policy: Controls.ScrollBar.AsNeeded
          }
          onMovementStarted: popup.readingAnchor = null
          onContentHeightChanged: {
            if (popup.readingAnchor) {
              Qt.callLater(popup.restoreReadingPosition)
              anchorRelease.restart()
            }
          }

          delegate: NotificationGroup {
            required property var historyGroup
            controller: popup.controller
            group: historyGroup
            service: popup.service
            width: historyView.width - (historyView.contentHeight > historyView.height ? 12 : 0)
          }
        }

        Row {
          id: emptyState
          anchors.centerIn: parent
          spacing: 8
          visible: popup.service.history.length === 0 && !popup.mutes.length
          LucideIcon {
            anchors.verticalCenter: parent.verticalCenter
            color: popup.controller.controlSecondaryText
            height: Design.icon.section
            source: popup.controller.icon("bell")
            width: height
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            color: popup.controller.controlPrimaryText
            font.family: popup.controller.fontFamily
            font.pixelSize: Design.typography.body
            text: "No notifications"
          }
        }
      }
    }
  }
}

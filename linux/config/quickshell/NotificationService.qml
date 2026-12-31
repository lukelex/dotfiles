import Quickshell
import Quickshell.Services.Notifications
import Quickshell.Io
import QtCore
import QtQml
import "NotificationDefaults.js" as NotificationDefaults
import "StatePaths.js" as State

QtObject {
  id: service
  property var backend: preferences?.backend ?? null
  property var bluetoothDevices: []

  property int historyLimit: 100
  property int popupLimit: 5
  property int popupGroupWindow: 30
  property int notificationGroupWindow: 5 * 60
  property var history: []
  property var popup: []
  property var popupReversed: []
  property var live: ({})
  // UI/history keys are durable; native IDs are meaningful only in this server run.
  property var nativeIds: ({})
  readonly property string historyIdPrefix: Date.now().toString(36) + "-" + Math.random().toString(36).slice(2)
  property int historyIdSequence: 0
  property int liveRevision: 0
  // Replacements update deadlines later in the same delivery callback.
  onLiveRevisionChanged: Qt.callLater(service.scheduleExpiry)
  onHoveredChanged: Qt.callLater(service.scheduleExpiry)
  // Keep deadline keys separate from the live object table. With matching
  // plain-object keys Qt can enumerate deleted deadlines after heavy churn.
  property var liveDeadlines: Object.create(null)
  property var osd: null
  // A native replacement can change or drop its sender-supplied tag.
  readonly property var tagMap: new Map()
  readonly property var liveTags: new Map()
  property var hovered: ({})
  property var _pendingBluetoothBatteries: ({})
  property double now: 0
  property bool doNotDisturb: false
  property bool preferencesLoaded: false

  readonly property Timer _bluetoothBatteryRetry: Timer {
    interval: 250
    repeat: true
    onTriggered: service.refreshBluetoothNotificationBatteries()
  }
  property bool scheduledDndActive: false
  property string dndScheduleError: ""
  property string dndScheduleStatus: ""
  readonly property bool dndScheduleEnabled: settings.dndScheduleEnabled
  readonly property int dndStartMinutes: settings.dndStartMinutes
  readonly property int dndEndMinutes: settings.dndEndMinutes
  readonly property int dndScheduleDays: settings.dndScheduleDays
  property bool notificationSoundsMuted: false
  property bool notificationSoundIsCritical: false
  readonly property bool allowCriticalDuringDnd: settings.allowCriticalDuringDnd
  property var applications: []
  property var temporaryMutes: []
  property string soundingApp: ""
  property Timer muteExpiry: Timer {
    onTriggered: service.updateMutes(service.temporaryMutes)
  }

  function updateMutes(entries) {
    const now = Date.now()
    const active = Array.isArray(entries) ? entries.filter(entry =>
      typeof entry?.key === "string" && typeof entry.name === "string"
      && entry.key === service.appKey({ appName: entry.name })
      && Number.isSafeInteger(entry.until) && entry.until > now && entry.until <= now + 26 * 3600000) : []
    const saved = JSON.stringify(active)
    if (settings.temporaryMutesJson !== saved) settings.temporaryMutesJson = saved
    if (JSON.stringify(service.temporaryMutes) !== saved) service.temporaryMutes = active
    service.muteExpiry.stop()
    if (active.length) {
      service.muteExpiry.interval = Math.min(...active.map(entry => entry.until - now))
      service.muteExpiry.start()
    }
  }

  function muteApplication(key, minutes) {
    const app = service.applications.find(entry => entry.key === key)
    if (![0, 15, 30, 60, 240, -1].includes(minutes) || (minutes && !app)) return
    const next = service.temporaryMutes.filter(entry => entry.key !== key)
    if (minutes) {
      const now = Date.now()
      const until = minutes === -1 ? new Date(now).setHours(24, 0, 0, 0) : now + minutes * 60000
      next.push({ key, name: app.appName, until })
      if (service.soundingApp === key) service.stopNotificationSound()
      service.history = service.history.map(record => service.appKey(record) === key
        ? Object.assign({}, record, { popupSuppressed: true }) : record)
      service.pendingPopupRecords = service.pendingPopupRecords.filter(record => service.appKey(record) !== key)
      service.syncPopup()
    }
    service.updateMutes(next)
  }
  onNotificationSoundsMutedChanged: {
    if (notificationSoundsMuted)
      service.stopNotificationSound()
  }
  property var githubSeenIds: ({})
  property int githubSeenRevision: 0
  property var historyGroups: []
  // Local reading state is independent of app activation and GitHub review state.
  property var unreadIds: new Set()

  function markRead(id) {
    if (!service.unreadIds.has(id)) return
    const remaining = new Set(service.unreadIds)
    remaining.delete(id)
    service.unreadIds = remaining
  }
  property int historyGroupSequence: 0
  readonly property var popupGroups: service.groupPopup(service.popupReversed)
  signal popupRecordAdded(var record)
  signal popupRecordRemoved(var id)
  signal popupRecordsCleared()
  signal historyRecordDismissed(string id)

  property var activationPendingId: null
  property var activationErrorId: null
  property string activationError: ""
  property string activationOutput: ""
  property var clearedHistory: []
  property Timer clearUndoTimer: Timer {
    interval: 8000
    onTriggered: service.clearedHistory = []
  }

  readonly property BackendAction focusAction: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => service.finishActivation(code, 0)
  }
  readonly property BackendAction profileAction: BackendAction {
    backend: service.backend
    onFinished: (code, text, error) => {
      if (code) service.activationError = error || "Could not lower the power profile."
    }
  }
  property Process windowFocus: Process {
    command: []
    stdout: StdioCollector { onStreamFinished: service.activationOutput = text }
    onExited: (exitCode, exitStatus) => service.finishActivation(exitCode, exitStatus)
  }

  property Timer activationTimer: Timer {
    interval: 9000
    onTriggered: {
      service.finishActivation(-1, 0)
      service.focusAction.cancel()
      service.windowFocus.running = false
    }
  }

  property Process lowerPowerProfile: Process {
    command: []
  }

  property Process notificationSound: Process {
    command: ["play", "-q", service.notificationSoundPath, "vol", "0.5"]
  }

  property string soundSelectionError: ""
  property bool soundPreviewCancelled: false
  readonly property bool soundPreviewPlaying: soundPreview.running || previewId !== 0
  property int soundSerial: 0
  property int previewId: 0
  property int alertId: 0
  readonly property string playbackError: "Could not play this file. Check that it exists and is a supported audio format."
  readonly property BackendChannel soundChannel: BackendChannel {
    backend: service.backend
    module: "sounds"
    active: true
    onReceived: result => service.finishSound(result)
    onInterrupted: {
      service.alertId = 0
      if (service.previewId)
        service.finishSound({ id: service.previewId, preview: true, ok: false })
    }
  }
  property Process soundPreview: Process {
    command: []
    onExited: (exitCode) => {
      if (!service.soundPreviewCancelled && exitCode !== 0)
        service.soundSelectionError = service.playbackError
    }
  }

  // Resolves theme icon names to concrete files when the QIcon theme lookup fails.
  // Qt caches the icon theme per process, so icons installed after the shell started
  // (e.g. a freshly shipped desktop entry icon) are invisible to Quickshell.iconPath()
  // until a restart. A filesystem search runs outside the QML thread and stays correct
  // for the shell's whole lifetime; results are cached by icon name.
  // Four possible icon names per history record, plus popups and visible app rows.
  readonly property int iconCacheLimit: historyLimit * 4 + 128
  property var iconFileCache: new Map()
  // An insertion-ordered Set is also the FIFO. Mutating it in place keeps
  // requests from invalidating the icon bindings that enqueue them.
  readonly property var iconFilePending: new Set()
  property int iconRevision: 0
  property int iconRequestId: 0
  readonly property BackendChannel iconChannel: BackendChannel {
    backend: service.backend
    module: "icons"
    active: false
    onReceived: result => {
      if (!service.iconTimeout.running || result?.id !== service.iconRequestId
          || result.name !== service.iconFilePending.values().next().value
          || !(result.path === null || (typeof result.path === "string" && result.path.startsWith("/"))))
        return
      service.iconTimeout.stop()
      service.iconFileLastLine = result.path || ""
      service.finishIconLookup()
    }
    onInterrupted: {
      if (service.iconTimeout.running)
        service.startIconLookup(true)
    }
  }
  readonly property Timer iconTimeout: Timer {
    interval: 3000
    onTriggered: service.startIconLookup(true)
  }
  readonly property string iconLookupScript:
    'name=$1\n' +
    'for dir in "$HOME/.local/share/icons/hicolor"/*/apps "$HOME/.local/share/icons"/*/*/apps \\\n' +
    '    /usr/share/icons/hicolor/*/apps /usr/share/icons/*/*/apps /usr/share/pixmaps; do\n' +
    '  for ext in png svg xpm; do\n' +
    '    if [ -f "$dir/$name.$ext" ]; then\n' +
    '      printf \'%s\\n\' "$dir/$name.$ext"\n' +
    '      exit 0\n' +
    '    fi\n' +
    '  done\n' +
    'done\n' +
    'exit 1'
  property string iconFileLastLine: ""
  property Process iconFileResolver: Process {
    command: []
    stdout: SplitParser {
      onRead: data => service.iconFileLastLine = String(data).trim()
    }
    onStarted: service.iconFileLastLine = ""
    onExited: service.finishIconLookup()
  }

  // Rate-limit alerts independently of explicit previews.
  property Timer notificationSoundTimer: Timer {
    interval: 3000
  }

  readonly property string defaultNotificationSoundPath: Quickshell.env("HOME")
    + "/dotfiles/sounds/icq-uh-oh.mp3"
  readonly property string customNotificationSoundPath: settings.soundFilePath
  readonly property string notificationSoundPath: customNotificationSoundPath || defaultNotificationSoundPath
  readonly property string notificationSoundName: customNotificationSoundPath
    ? customNotificationSoundPath.split("/").pop() : "ICQ (default)"
  readonly property string popupCorner: settings.popupCorner
  readonly property int popupDurationSeconds: settings.popupDurationSeconds
  readonly property string popupMonitor: settings.popupMonitor
  readonly property bool popupPreviews: settings.popupPreviews
  readonly property bool reduceMotion: settings.reduceMotion
  readonly property string lockScreenPrivacy: settings.lockScreenPrivacy
  readonly property int historyRetentionDays: settings.historyRetentionDays
  property bool historyBeingRead: false
  onHistoryBeingReadChanged: {
    Qt.callLater(service.scheduleAges)
    if (!historyBeingRead)
      service.pruneHistory()
  }

  property Settings preferenceStore: Settings {
    id: settings
    location: State.existing("notifications.conf")
    property string temporaryMutesJson: "[]"
    property string historyJson: "[]"
    property string githubSeenJson: "[]"
    property string applicationsJson: "[]"
    property string soundFilePath: ""
    property string popupCorner: "top-right"
    property int popupDurationSeconds: 20
    property string popupMonitor: "all"
    property bool popupPreviews: true
    property bool reduceMotion: false
    property string lockScreenPrivacy: "show"
    property int historyRetentionDays: 0
    property bool doNotDisturb: false
    property bool dndScheduleEnabled: false
    property int dndStartMinutes: 22 * 60
    property int dndEndMinutes: 8 * 60
    property int dndScheduleDays: 127
    property double dndOverrideUntil: 0
    property bool dndOverrideEnabled: false
    property bool notificationSoundsMuted: false
    property bool allowCriticalDuringDnd: false

    onDoNotDisturbChanged: { if (!service.importingPreferences) service.refreshDndSchedule() }
    onNotificationSoundsMutedChanged: service.notificationSoundsMuted = notificationSoundsMuted
  }

  property var preferences: null
  property bool importingPreferences: false
  property string importedNotifications: ""
  readonly property var portableKeys: ["soundFilePath", "popupCorner", "popupDurationSeconds", "popupMonitor", "popupPreviews", "reduceMotion", "lockScreenPrivacy", "historyRetentionDays", "doNotDisturb", "dndScheduleEnabled", "dndStartMinutes", "dndEndMinutes", "dndScheduleDays", "notificationSoundsMuted", "allowCriticalDuringDnd"]
  property Connections portableReader: Connections {
    target: service.preferences
    function onDataChanged() { service.importPreferences() }
    function onReadyChanged() { service.importPreferences() }
  }
  function importPreferences() {
    if (!preferences || !preferences.ready)
      return
    const values = preferences.data.notifications || {}
    const serialized = JSON.stringify(values)
    if (serialized === importedNotifications)
      return
    importedNotifications = serialized
    importingPreferences = true
    const scheduleChanged = ["dndScheduleEnabled", "dndStartMinutes", "dndEndMinutes", "dndScheduleDays"]
      .some(key => values[key] !== undefined && values[key] !== settings[key])
    for (const key of portableKeys)
      if (values[key] !== undefined)
        settings[key] = values[key]
    if (values.applications !== undefined) {
      settings.applicationsJson = JSON.stringify(values.applications)
      service.loadApplications()
      const blocked = new Set(service.applications.filter(app => !app.enabled).map(app => app.key))
      if (blocked.size) {
        service.history = service.history.map(record => !record.popupSuppressed && blocked.has(service.appKey(record))
          ? Object.assign({}, record, { popupSuppressed: true }) : record)
        service.pendingPopupRecords = service.pendingPopupRecords.filter(record => !blocked.has(service.appKey(record)))
      }
    }
    if (scheduleChanged)
      settings.dndOverrideUntil = 0
    settings.sync()
    service.refreshDndSchedule()
    if (service.doNotDisturb)
      service.suppressDndRecords()
    service.pruneHistory()
    service.syncPopup()
    importingPreferences = false
  }
  function savePortablePreferences() {
    if (preferences && preferences.ready && !importingPreferences)
      portableSave.restart()
  }
  property Timer portableSave: Timer {
    interval: 250
    onTriggered: {
      const changes = {}
      const saved = service.preferences.data.notifications || {}
      for (const key of service.portableKeys)
        if (saved[key] !== settings[key])
          changes["notifications." + key] = settings[key]
      const apps = JSON.parse(settings.applicationsJson)
      if (JSON.stringify(saved.applications) !== JSON.stringify(apps))
        changes["notifications.applications"] = apps
      service.preferences.setMany(changes)
    }
  }
  property Connections portableWriter: Connections {
    target: settings
    function onApplicationsJsonChanged() { service.savePortablePreferences() }
    function onSoundFilePathChanged() { service.savePortablePreferences() }
    function onPopupCornerChanged() { service.savePortablePreferences() }
    function onPopupDurationSecondsChanged() { service.savePortablePreferences() }
    function onPopupMonitorChanged() { service.savePortablePreferences() }
    function onPopupPreviewsChanged() { service.savePortablePreferences() }
    function onReduceMotionChanged() { service.savePortablePreferences() }
    function onLockScreenPrivacyChanged() { service.savePortablePreferences() }
    function onHistoryRetentionDaysChanged() { service.savePortablePreferences() }
    function onDoNotDisturbChanged() { service.savePortablePreferences() }
    function onDndScheduleEnabledChanged() { service.savePortablePreferences() }
    function onDndStartMinutesChanged() { service.savePortablePreferences() }
    function onDndEndMinutesChanged() { service.savePortablePreferences() }
    function onDndScheduleDaysChanged() { service.savePortablePreferences() }
    function onNotificationSoundsMutedChanged() { service.savePortablePreferences() }
    function onAllowCriticalDuringDndChanged() { service.savePortablePreferences() }
  }

  property NotificationServer server: NotificationServer {
    id: server
    bodySupported: true
    actionsSupported: true
    imageSupported: true
    keepOnReload: false
    extraHints: ["wired-tag", "value", "suppress-sound", "x-github-review-url", "x-github-review-repository", "x-github-review-number", "x-github-review-title", "x-github-review-status", "x-github-review-author", "x-github-review-state"]

    onNotification: n => service.handleNotification(n)
  }

  function scheduleExpiry() {
    let next = Infinity
    for (const id of Object.keys(service.liveDeadlines)) {
      const deadline = service.liveDeadlines[id]
      if (deadline > 0 && !service.hovered[id])
        next = Math.min(next, deadline)
    }
    service.expiryTimer.stop()
    if (Number.isFinite(next)) {
      service.expiryTimer.interval = Math.max(1, Math.min(2147483647, next - Date.now()))
      service.expiryTimer.start()
    }
  }

  onPopupChanged: Qt.callLater(service.scheduleAges)
  onHistoryChanged: if (service.historyBeingRead) Qt.callLater(service.scheduleAges)

  function scheduleAges() {
    service.ageTimer.stop()
    if (!service.historyBeingRead && !service.popup.length)
      return
    const now = Date.now()
    service.now = now
    let next = Infinity
    function consider(record) {
      if (!Number.isFinite(record.time)) return
      const start = record.time * 1000
      const age = Math.max(0, now - start)
      const unit = age < 3600000 ? 60000 : age < 86400000 ? 3600000
        : age < 604800000 ? 86400000 : 604800000
      next = Math.min(next, start + (Math.floor(age / unit) + 1) * unit)
    }
    for (const record of service.popup) consider(record)
    if (service.historyBeingRead)
      for (const record of service.history) consider(record)
    // The minute clock handles longer delays, midnight and resume.
    if (next <= now + 60000) {
      service.ageTimer.interval = Math.max(1, Math.ceil(next - now))
      service.ageTimer.start()
    }
  }

  property Timer ageTimer: Timer {
    onTriggered: service.scheduleAges()
  }

  property Timer expiryTimer: Timer {
    onTriggered: {
      service.now = Date.now()
      service.expireDue()
      service.scheduleExpiry()
    }
  }

  property SystemClock scheduleClock: SystemClock {
    precision: SystemClock.Minutes
    onDateChanged: {
      service.refreshDndSchedule(true)
      if (service.temporaryMutes.length) service.updateMutes(service.temporaryMutes)
      if (service.historyBeingRead || service.popup.length)
        service.scheduleAges()
      if (service.preferencesLoaded && service.history.length && service.historyRetentionDays > 0)
        service.pruneHistory()
      // Reconcile wall-clock deadlines after suspend or a clock change.
      if (service.expiryTimer.running) service.scheduleExpiry()
    }
  }

  property Timer osdTimer: Timer {
    id: osdTimer

    interval: service.preferences ? service.preferences.value("display.osdDurationMs", 1500) : 1500
    onTriggered: service.replaceOsd(null)
  }

  Component.onCompleted: {
    service.now = Date.now()
    service.loadInitial()
    let mutes = []
    try { mutes = JSON.parse(settings.temporaryMutesJson) } catch (_) {}
    service.updateMutes(mutes)
  }

  function loadInitial() {
    service.loadApplications()
    let historyLoaded = false
    let seenLoaded = false
    try {
      const parsed = JSON.parse(settings.historyJson)
      service.history = service.restoreHistory(parsed)
      historyLoaded = Array.isArray(parsed)
    } catch (error) {
      service.history = []
    }
    try {
      const seen = JSON.parse(settings.githubSeenJson)
      seenLoaded = Array.isArray(seen)
      if (seenLoaded) {
        for (const id of seen) {
          if ((typeof id === "number" && Number.isSafeInteger(id) && id > 0)
              || (typeof id === "string" && id.length > 0))
            service.githubSeenIds[service.restoredId(id)] = true
        }
      }
    } catch (error) {
      service.githubSeenIds = {}
    }
    service.doNotDisturb = settings.doNotDisturb
    service.notificationSoundsMuted = settings.notificationSoundsMuted
    service.migrateApplicationDefaults(service.history)
    // Deterministic legacy IDs make these two settings safe to migrate separately.
    const historyJson = JSON.stringify(service.history.map(service.sanitizeRecord))
    if (historyLoaded && settings.historyJson !== historyJson)
      settings.historyJson = historyJson
    const seenJson = JSON.stringify(Object.keys(service.githubSeenIds))
    if (seenLoaded && settings.githubSeenJson !== seenJson)
      settings.githubSeenJson = seenJson
    service.historyGroups = service.groupHistory(service.history)
    service.pruneHistory()
    service.syncPopup()
    service.preferencesLoaded = true
    service.refreshDndSchedule()
  }

  function saveHistory() {
    historySaveTimer.restart()
  }

  function setHistoryRetentionDays(days) {
    if (![0, 1, 7, 30].includes(days))
      return
    settings.historyRetentionDays = days
    service.pruneHistory()
  }

  function pruneHistory() {
    if (!(service.historyRetentionDays > 0) || service.historyBeingRead)
      return
    const cutoff = Date.now() / 1000 - service.historyRetentionDays * 86400
    const retained = service.history.filter(record => record.time >= cutoff
      || service.live[record.id] || service.hovered[record.id])
    if (retained.length === service.history.length)
      return
    service.history = retained
    service.historyGroups = service.groupHistory(retained)
    service.saveHistory()
  }

  function loadApplications() {
    const applications = []
    const keys = new Set()
    try {
      const parsed = JSON.parse(settings.applicationsJson)
      if (Array.isArray(parsed)) {
        for (const entry of parsed) {
          if (!entry || typeof entry.appName !== "string" || !entry.appName.trim())
            continue
          const appName = entry.appName.trim()
          const key = service.appKey({ appName: appName })
          if (keys.has(key))
            continue
          keys.add(key)
          applications.push({ key: key, appName: appName,
            enabled: entry.enabled !== false, sound: entry.sound !== false })
        }
      }
    } catch (error) {}
    service.applications = applications
  }

  function applicationEntry(record, key) {
    return { key: key, appName: String(record.appName || "Unknown").trim() || "Unknown",
      enabled: true, sound: true }
  }

  function trackApplication(record) {
    const key = service.appKey(record)
    const existing = service.applications.find(entry => entry.key === key)
    if (existing)
      return existing
    const entry = service.applicationEntry(record, key)
    service.applications = service.applications.concat([entry])
    settings.applicationsJson = JSON.stringify(service.applications)
    return entry
  }

  function migrateApplicationDefaults(history = []) {
    // Saved choices precede defaults, then first-seen senders in history order.
    const apps = new Map(service.applications.map(app => [app.key, app]))
    for (const entry of NotificationDefaults.applications) {
      const key = service.appKey(entry)
      if (!apps.has(key))
        apps.set(key, Object.assign({}, entry, { key }))
    }
    for (let i = history.length - 1; i >= 0; i--) {
      const key = service.appKey(history[i])
      if (!apps.has(key))
        apps.set(key, service.applicationEntry(history[i], key))
    }
    if (apps.size === service.applications.length)
      return
    service.applications = Array.from(apps.values())
    settings.applicationsJson = JSON.stringify(service.applications)
  }

  function setApplicationPreference(key, preference, enabled) {
    if (!["enabled", "sound"].includes(preference) || typeof enabled !== "boolean")
      return
    const entry = service.applications.find(app => app.key === key)
    if (!entry || entry[preference] === enabled)
      return
    service.applications = service.applications.map(app => app.key === key
      ? Object.assign({}, app, { [preference]: enabled }) : app)
    settings.applicationsJson = JSON.stringify(service.applications)
    if (preference === "enabled" && !enabled) {
      // Keep old history, but never replay its popups after re-enabling an app.
      service.history = service.history.map(record => service.appKey(record) === key
        ? Object.assign({}, record, { popupSuppressed: true }) : record)
      service.pendingPopupRecords = service.pendingPopupRecords.filter(record => service.appKey(record) !== key)
      service.saveHistory()
      service.syncPopup()
    }
  }

  function restoreHistory(parsed) {
    if (!Array.isArray(parsed))
      return []
    const records = []
    const ids = new Set()
    for (const value of parsed) {
      if (!value || typeof value !== "object" || Array.isArray(value)
          || !((typeof value.id === "number" && Number.isSafeInteger(value.id) && value.id > 0)
            || (typeof value.id === "string" && value.id.length > 0))
          || typeof value.time !== "number" || !Number.isFinite(value.time) || value.time < 0
          || ids.has(service.restoredId(value.id)))
        continue
      const record = { id: service.restoredId(value.id), time: value.time, actions: [], expiresAt: 0, popupSuppressed: true }
      for (const key of ["tag", "appName", "appIcon", "desktopEntry", "image", "summary", "body",
          "githubReviewUrl", "githubRepository", "githubNumber", "githubTitle", "githubStatus",
          "githubAuthor", "githubReviewState"])
        record[key] = typeof value[key] === "string" ? value[key] : ""
      record.appName = record.appName || "Unknown"
      record.browserNotification = value.browserNotification === true
      record.urgency = ["low", "normal", "critical"].includes(value.urgency) ? value.urgency : "normal"
      record.value = typeof value.value === "number" && Number.isFinite(value.value) ? value.value : -1
      records.push(service.sanitizeRecord(record))
      ids.add(record.id)
      if (records.length >= service.historyLimit)
        break
    }
    return records
  }

  function restoredId(id) {
    const key = String(id)
    return key.startsWith("history:") ? key : "history:legacy:" + key
  }

  function newHistoryId() {
    let id
    do {
      id = "history:" + service.historyIdPrefix + ":" + (++service.historyIdSequence)
    } while (service.live[id] || service.githubSeenIds[id] || service.history.some(record => record.id === id))
    return id
  }

  function releaseLive(id, notification) {
    // A late closed signal from a replaced native object cannot release its successor.
    if (!notification || service.live[id] !== notification)
      return
    delete service.live[id]
    delete service.liveDeadlines[id]
    delete service.hovered[id]
    const nativeId = notification.id
    if (service.nativeIds[nativeId] === id)
      delete service.nativeIds[nativeId]
    const tag = service.liveTags.get(id)
    if (tag && service.tagMap.get(tag) === notification)
      service.tagMap.delete(tag)
    service.liveTags.delete(id)
    service.liveRevision++
  }

  property Timer historySaveTimer: Timer {
    interval: 250
    onTriggered: settings.historyJson = JSON.stringify(service.history.slice(0, service.historyLimit).map(service.sanitizeRecord))
  }

  property Timer historyGroupTimer: Timer {
    interval: 33
    onTriggered: service.historyGroups = service.groupHistory(service.history)
  }

  property var pendingPopupRecords: []
  property Timer popupUpdateTimer: Timer {
    interval: 16
    onTriggered: {
      const pending = service.pendingPopupRecords
      service.pendingPopupRecords = []
      service.syncPopup()
      for (const record of pending) {
        if (service.popup.some(entry => entry.id === record.id))
          service.popupRecordAdded(record)
      }
    }
  }

  // Battery status shares one slot, but its original tag selects the icon and actions.
  function replacementTag(tag) {
    return ["battery-low", "battery-critical", "battery-charging"].includes(tag) ? "battery" : tag
  }

  function handleNotification(notification) {
    // A delivery can reach a quiet-hours boundary before the clock tick.
    service.refreshDndSchedule(true)
    const hints = notification.hints || {}
    const senderTag = String(hints["wired-tag"] || "")
    const tag = senderTag && service.replacementTag(senderTag)
    const value = typeof hints["value"] === "number" ? hints["value"] : -1
    const existingId = service.nativeIds[notification.id]

    const previous = tag && service.tagMap.get(tag)
    if (previous && previous !== notification) {
      service.releaseLive(service.nativeIds[previous.id], previous)
      previous.expire()
    }

    notification.tracked = true
    const id = existingId || service.newHistoryId()
    const alreadyTracked = service.live[id] === notification
    service.nativeIds[notification.id] = id
    service.live[id] = notification
    service.liveRevision++
    const previousTag = service.liveTags.get(id)
    if (previousTag && previousTag !== tag) {
      service.tagMap.delete(previousTag)
      service.liveTags.delete(id)
    }
    if (tag) {
      service.tagMap.set(tag, notification)
      service.liveTags.set(id, tag)
    }

    if (!alreadyTracked) {
      notification.closed.connect(() => {
        service.releaseLive(id, notification)
        Qt.callLater(service.syncPopup)
      })
      // Native replacements mutate this object without emitting server.notification.
      // Coalesce its property signals so snapshots see the complete replacement.
      const refresh = () => {
        if (service.live[id] === notification)
          service.handleNotification(notification)
      }
      const scheduleRefresh = () => Qt.callLater(refresh)
      for (const property of ["expireTimeout", "appName", "appIcon", "summary", "body",
          "urgency", "actions", "desktopEntry", "image", "hints"]) {
        const changed = notification[property + "Changed"]
        if (changed)
          changed.connect(scheduleRefresh)
      }
    }

    const record = service.buildRecord(notification, senderTag, value, id)
    if (service.isSystemOsd(record)) {
      delete service.liveDeadlines[id]
      service.replaceOsd(record)
      return
    }

    // An in-place replacement can turn the OSD into an ordinary notification.
    if (service.osd?.id === id) {
      service.osdTimer.stop()
      service.osd = null
    }

    const application = service.trackApplication(record)
    if (!application.enabled) {
      notification.dismiss()
      service.releaseLive(record.id, notification)
      service.syncPopup()
      return
    }
    service.liveDeadlines[record.id] = record.expiresAt
    const muted = service.temporaryMutes?.some(entry => entry.key === application.key && entry.until > Date.now())
    if (muted) record.popupSuppressed = true
    service.addHistory(record)
    if (muted || service.isDndSuppressed(record))
      return
    if (application.sound && hints["suppress-sound"] !== true)
      service.playNotificationSound(record)
    service.pendingPopupRecords = service.pendingPopupRecords
      .filter(entry => entry.id !== record.id).concat([record]).slice(-service.popupLimit)
    popupUpdateTimer.start()
  }

  function startSound(preview) {
    const id = ++service.soundSerial
    if (service.soundChannel.request({ action: "play", id, preview, path: service.notificationSoundPath })) {
      if (preview) service.previewId = id
      else service.alertId = id
    } else if (preview) {
      service.soundPreview.command = ["play", "-q", service.notificationSoundPath, "trim", "0", "10", "vol", "0.5"]
      service.soundPreview.running = true
    } else {
      service.notificationSound.running = true
    }
  }

  function finishSound(result) {
    if (!result?.id || typeof result.ok !== "boolean") return
    if (result.preview === true && result.id === service.previewId) {
      service.previewId = 0
      if (!result.ok) service.soundSelectionError = service.playbackError
    } else if (result.preview === false && result.id === service.alertId) {
      service.alertId = 0
    }
  }

  function stopNotificationSound() {
    if (service.alertId)
      service.soundChannel.request({ action: "stop", id: service.alertId, preview: false })
    service.alertId = 0
    service.notificationSound.running = false
  }

  function playNotificationSound(record) {
    if (service.notificationSoundsMuted || service.isDndSuppressed(record)
        || service.notificationSoundTimer.running || service.notificationSound.running || service.alertId)
      return

    service.notificationSoundIsCritical = !!record && record.urgency === "critical"
    service.soundingApp = record ? service.appKey(record) : ""
    service.startSound(false)
    service.notificationSoundTimer.start()
  }

  function isDndSuppressed(record) {
    if (record && (record.tag === "battery-low" || record.tag === "battery-critical"))
      return false
    return service.doNotDisturb && !(service.allowCriticalDuringDnd && record && record.urgency === "critical")
  }

  function setAllowCriticalDuringDnd(enabled) {
    if (typeof enabled !== "boolean" || enabled === service.allowCriticalDuringDnd)
      return
    settings.allowCriticalDuringDnd = enabled
    if (service.doNotDisturb && !enabled)
      service.suppressDndRecords()
    service.syncPopup()
  }

  function suppressDndRecords() {
    if (!service.allowCriticalDuringDnd || !service.notificationSoundIsCritical)
      service.stopNotificationSound()
    // Suppression persists per record so later preference changes never replay old alerts.
    service.history = service.history.map(record => service.isDndSuppressed(record)
      ? Object.assign({}, record, { popupSuppressed: true }) : record)
    service.pendingPopupRecords = service.pendingPopupRecords.filter(record => !service.isDndSuppressed(record))
    service.saveHistory()
  }

  function setPopupCorner(corner) {
    if (["top-right", "top-left", "bottom-right", "bottom-left"].includes(corner))
      settings.popupCorner = corner
  }

  function setPopupDurationSeconds(seconds) {
    if ([0, 5, 10, 20, 30, 60].includes(seconds))
      settings.popupDurationSeconds = seconds
  }

  function setPopupPreviews(enabled) {
    if (typeof enabled === "boolean")
      settings.popupPreviews = enabled
  }

  function setReduceMotion(enabled) {
    if (typeof enabled === "boolean")
      settings.reduceMotion = enabled
  }

  function setLockScreenPrivacy(mode) {
    if (["show", "redact", "hide"].includes(mode)) {
      settings.lockScreenPrivacy = mode
      settings.sync()
    }
  }

  function popupDisplayRecord(record) {
    if (service.popupPreviews)
      return record
    // Use only application identity for imagery: sender images and action labels can contain private content.
    return {
      id: record.id, appName: record.appName, desktopEntry: record.desktopEntry || "",
      summary: "New notification", body: "", appIcon: "", image: "", actions: [], value: -1,
      urgency: record.urgency, time: record.time
    }
  }

  function setPopupMonitor(monitor) {
    if (typeof monitor === "string" && monitor.length > 0)
      settings.popupMonitor = monitor
  }

  function popupScreenMatches(name, screens, focusedName) {
    if (service.popupMonitor === "all")
      return true
    const names = screens.map(screen => screen.name)
    const preferred = names.includes(service.popupMonitor) ? service.popupMonitor
      : names.includes(focusedName) ? focusedName : names[0]
    return name === preferred
  }

  function setNotificationSoundFile(fileUrl) {
    const url = String(fileUrl || "")
    let path = ""
    if (url) {
      try {
        if (!/^file:\/\/(?:localhost)?\//.test(url))
          throw new Error("Not a local file")
        path = decodeURIComponent(url.replace(/^file:\/\/(?:localhost)?/, ""))
        if (path.includes("\u0000") || path.endsWith("/"))
          throw new Error("Not a file path")
      } catch (error) {
        service.soundSelectionError = "Choose an audio file stored on this computer."
        return false
      }
    }
    service.stopSoundPreview()
    service.soundSelectionError = ""
    settings.soundFilePath = path
    return true
  }

  function previewNotificationSound() {
    if (service.soundPreviewPlaying)
      return
    service.soundSelectionError = ""
    service.soundPreviewCancelled = false
    // Explicit preview is available even while sounds or notifications are muted.
    service.startSound(true)
  }

  function stopSoundPreview() {
    if (service.previewId)
      service.soundChannel.request({ action: "stop", id: service.previewId, preview: true })
    service.previewId = 0
    service.soundPreviewCancelled = true
    service.soundPreview.running = false
  }

  function isSystemOsd(record) {
    return record.appName === "System" && ["Brightness", "Volume", "Microphone"].includes(record.summary)
  }

  function replaceOsd(record) {
    const previous = service.osd
    service.osd = record
    if (record)
      service.osdTimer.restart()

    // Only the current overlay has a timer. Retire displaced native deliveries
    // immediately, but keep the same delivery alive during in-place updates.
    if (!previous?.id || previous.id === record?.id)
      return
    const notification = service.live[previous.id]
    if (notification) {
      service.releaseLive(previous.id, notification)
      notification.expire()
    }
  }

  function showOsd(summary, value, iconName, label, screenLabels = null) {
    // Repeated keys at a limit extend visibility without updating every screen.
    const current = service.osd
    if (current && !current.id && !screenLabels && !current.osdScreenLabels
        && current.summary === summary && current.value === value
        && current.osdIconName === iconName && current.osdLabel === (label || "")) {
      service.osdTimer.restart()
      return
    }

    // Internal overlays have no native delivery or history entry.
    service.replaceOsd({
      appIcon: iconName,
      osdIconName: iconName,
      osdLabel: label || "",
      osdScreenLabels: screenLabels,
      summary: summary,
      value: value
    })
  }

  function buildRecord(notification, tag, value, id) {
    const actions = service.buildActions(notification, tag)
    const browserNotification = service.isBrowserIcon(notification.appIcon)

    let urgency = "normal"
    if (notification.urgency === NotificationUrgency.Critical)
      urgency = "critical"
    else if (notification.urgency === NotificationUrgency.Low)
      urgency = "low"

    urgency = service.effectiveUrgency(notification, urgency)

    const record = {
      id: id,
      nativeId: notification.id,
      tag: tag,
      appName: service.isTeamsNotification(notification) ? "Microsoft Teams" : notification.appName || "",
      appIcon: notification.appIcon || "",
      browserNotification: browserNotification,
      desktopEntry: notification.desktopEntry || "",
      image: notification.image || "",
      summary: notification.summary || "",
      body: service.bluetoothConnectedBody(notification),
      githubReviewUrl: String((notification.hints || {})["x-github-review-url"] || ""),
      githubRepository: String((notification.hints || {})["x-github-review-repository"] || ""),
      githubNumber: String((notification.hints || {})["x-github-review-number"] || ""),
      githubTitle: String((notification.hints || {})["x-github-review-title"] || ""),
      githubStatus: String((notification.hints || {})["x-github-review-status"] || ""),
      githubAuthor: String((notification.hints || {})["x-github-review-author"] || ""),
      githubReviewState: String((notification.hints || {})["x-github-review-state"] || ""),
      urgency: urgency,
      value: value,
      actions: actions,
      popupSuppressed: service.isDndSuppressed({ urgency: urgency }),
      time: Math.floor(Date.now() / 1000),
      expiresAt: service.computeExpiry(notification, urgency)
    }
    // Store the visible body rather than Chromium's transient origin prefix, so
    // the message stays correct after its browser icon is discarded from history.
    record.body = service.displayBody(record)
    delete service._pendingBluetoothBatteries[id]
    if (record.summary === "Bluetooth device connected" && record.body === (notification.body || "")) {
      service._pendingBluetoothBatteries[id] = { body: record.body, deadline: Date.now() + 15000 }
      service._bluetoothBatteryRetry.start()
    }
    return record
  }

  function refreshBluetoothNotificationBatteries() {
    let changed = false
    for (const id of Object.keys(service._pendingBluetoothBatteries)) {
      const pending = service._pendingBluetoothBatteries[id]
      const record = service.history.find(entry => entry.id === id)
      if (!record || Date.now() > pending.deadline) {
        delete service._pendingBluetoothBatteries[id]
        continue
      }
      const body = service.bluetoothConnectedBody({ summary: record.summary, body: pending.body })
      if (body === pending.body)
        continue
      const updated = Object.assign({}, record, { body: body })
      service.history = service.history.map(entry => entry.id === id ? updated : entry)
      service.pendingPopupRecords = service.pendingPopupRecords.map(entry => entry.id === id ? updated : entry)
      delete service._pendingBluetoothBatteries[id]
      changed = true
    }
    if (changed) {
      historyGroupTimer.start()
      service.saveHistory()
      service.syncPopup()
    }
    if (!Object.keys(service._pendingBluetoothBatteries).length)
      service._bluetoothBatteryRetry.stop()
  }

  function bluetoothConnectedBody(notification): string {
    const body = String(notification.body || "")
    if (notification.summary !== "Bluetooth device connected")
      return body

    const connected = service.bluetoothDevices.filter(device => device.connected
      && device.batteryAvailable && Number.isFinite(device.battery)
      && device.battery >= 0 && device.battery <= 1)
    if (!connected.length)
      return body

    const text = String(notification.summary || "") + "\n" + body
    const matching = connected.filter(device => device.name && text.toLowerCase().includes(device.name.toLowerCase()))
    const connectedDevices = service.bluetoothDevices.filter(device => device.connected)
    // Never borrow another device's battery while this device's reading is pending.
    const device = matching.length === 1 ? matching[0]
      : !body && connectedDevices.length === 1 && connected.length === 1 ? connected[0] : null
    if (!device)
      return body

    const battery = Math.round(device.battery * 100) + "%"
    return body ? body + "\nBattery: " + battery : "Battery: " + battery
  }

  function buildActions(notification, tag) {
    const actions = []
    for (let index = 0; index < notification.actions.length; index++) {
      const action = notification.actions[index]
      if (action.text)
        actions.push({ identifier: action.identifier, text: action.text, sourceIndex: index })
    }

    if (tag === "battery-low" && (notification.hints || {})["x-power-profile-can-lower"] === true)
      actions.push({ identifier: "lower-profile", text: "Use lower power profile", sourceIndex: -1 })

    return actions
  }

  function computeExpiry(notification, urgency) {
    if (urgency === "critical")
      return 0
    if (notification.expireTimeout === 0 && !service.isTeamsNotification(notification))
      return 0
    if (notification.expireTimeout > 0)
      return Date.now() + notification.expireTimeout
    return service.popupDurationSeconds > 0 ? Date.now() + service.popupDurationSeconds * 1000 : 0
  }

  function effectiveUrgency(notification, urgency) {
    if (urgency === "critical" && service.isTeamsNotification(notification)
        && !service.isTeamsUrgent(notification))
      return "normal"
    return urgency
  }

  function addHistory(record) {
    const tag = service.replacementTag(record.tag)
    const next = service.history.filter(entry => entry.id !== record.id
      && (!tag || service.replacementTag(entry.tag) !== tag))
    next.unshift(record)
    service.history = next.slice(0, service.historyLimit)
    const unread = new Set([record.id])
    for (const entry of service.history.concat(service.clearedHistory)) {
      if (service.unreadIds.has(entry.id)) unread.add(entry.id)
    }
    service.unreadIds = unread
    historyGroupTimer.start()
    service.saveHistory()
  }

  function expireDue() {
    let changed = false
    for (const id of Object.keys(service.liveDeadlines)) {
      const deadline = service.liveDeadlines[id]
      if (deadline === 0 || deadline > service.now || service.hovered[id])
        continue
      changed = true
      const notification = service.live[id]
      delete service.liveDeadlines[id]
      if (notification)
        notification.expire()
      service.releaseLive(id, notification)
    }
    if (changed)
      service.syncPopup()
  }

  function syncPopup() {
    const cutoff = Date.now()
    const previousPopup = service.popup
    const hovered = service.hovered
    const hasHover = Object.values(hovered).some(Boolean)
    const candidates = []
    let pinned = 0
    for (const record of service.history) {
      // Only a hovered card further down can displace a newer one.
      if (!hasHover && candidates.length >= service.popupLimit)
        break
      const reading = hovered[record.id]
      if (!reading && candidates.length >= service.popupLimit)
        continue
      if (!service.live[record.id] || record.popupSuppressed || service.isDndSuppressed(record)
          || !(reading || record.expiresAt === 0 || record.expiresAt > cutoff))
        continue
      candidates.push(record)
      if (reading)
        pinned++
    }
    let slots = service.popupLimit - pinned
    const nextPopup = candidates.length <= service.popupLimit ? candidates
      : candidates.filter(record => hovered[record.id] || slots-- > 0)

    // A replacement can keep its ID while changing content or actions.
    if (previousPopup.length === nextPopup.length
        && nextPopup.every((record, index) => previousPopup[index] === record))
      return

    for (const record of previousPopup) {
      if (!nextPopup.some(entry => entry.id === record.id))
        service.popupRecordRemoved(record.id)
    }

    service.popup = nextPopup
    service.popupReversed = service.popup.slice().reverse()
  }

  function appKey(record) {
    return (String(record.appName || "Unknown").trim() || "Unknown").toLowerCase()
  }

  function groupHistory(records) {
    const previousKeys = new Map()
    for (const group of service.historyGroups) {
      for (const record of group.records)
        previousKeys.set(record.id, group.key)
    }
    const usedKeys = new Set()
    const groups = []
    let previousApp = ""
    let group = null

    for (const record of records) {
      const app = service.appKey(record)
      const first = group && group.records[0]
      if (!first || previousApp !== app || first.urgency !== record.urgency
          || Math.abs(record.time - first.time) > service.notificationGroupWindow) {
        group = { key: "", records: [] }
        groups.push(group)
      }
      group.records.push(record)
      previousApp = app

      // The first surviving member claims the old key, even after a split.
      const key = previousKeys.get(record.id)
      if (!group.key && key && !usedKeys.has(key)) {
        group.key = key
        usedKeys.add(key)
      }
    }
    for (const entry of groups) {
      if (!entry.key)
        entry.key = "history-" + (++service.historyGroupSequence)
    }
    return groups
  }

  function groupPopup(records) {
    const groups = []

    for (const record of records) {
      const previousGroup = groups[groups.length - 1]
      const previousRecord = previousGroup ? previousGroup.records[previousGroup.records.length - 1] : null
      const firstRecord = previousGroup ? previousGroup.records[0] : null
      const isConsecutive = previousGroup
        && previousGroup.key === service.appKey(record)
        && record.urgency === previousRecord.urgency
        && record.time - previousRecord.time <= service.popupGroupWindow
        && Math.abs(record.time - firstRecord.time) <= service.notificationGroupWindow

      if (isConsecutive) {
        previousGroup.records.push(record)
      } else {
        groups.push({ key: service.appKey(record), records: [record] })
      }
    }

    return groups
  }

  function dismissRecord(id) {
    const notification = service.live[id]
    if (notification)
      notification.dismiss()
    service.releaseLive(id, notification)
    if (service.osd && service.osd.id === id) {
      service.osdTimer.stop()
      service.osd = null
    }
    service.history = service.history.filter(record => record.id !== id)
    service.historyRecordDismissed(id)
    service.historyGroups = service.historyGroups.map(group => group.records.some(record => record.id === id)
      ? { key: group.key, records: group.records.filter(record => record.id !== id) } : group)
      .filter(group => group.records.length > 0)
    service.saveHistory()
    service.syncPopup()
  }

  function dismissRecords(records) {
    const ids = ({})

    for (const record of records) {
      ids[record.id] = true
      const notification = service.live[record.id]
      if (notification)
        notification.dismiss()
      service.releaseLive(record.id, notification)
    }

    service.history = service.history.filter(record => !ids[record.id])
    service.historyGroups = service.groupHistory(service.history)
    service.saveHistory()
    service.syncPopup()
  }

  function dismissTag(tag) {
    const notification = service.tagMap.get(String(tag || ""))
    if (notification)
      service.dismissRecord(service.nativeIds[notification.id])
  }

  function clearHistory() {
    service.clearedHistory = []
    service.clearUndoTimer.stop()
    for (const id of Object.keys(service.live)) {
      const notification = service.live[id]
      if (notification)
        notification.dismiss()
      delete service.hovered[id]
    }
    service.live = {}
    service.nativeIds = {}
    service.liveRevision++
    service.liveDeadlines = Object.create(null)
    service.tagMap.clear()
    service.liveTags.clear()
    service.history = []
    service.historyGroups = []
    service.popup = []
    service.popupReversed = []
    service.popupRecordsCleared()
    service.osdTimer.stop()
    service.osd = null
    service.saveHistory()
  }

  function clearVisible() {
    for (const id of Object.keys(service.live)) {
      const notification = service.live[id]
      if (notification)
        notification.dismiss()
      delete service.hovered[id]
    }
    service.live = {}
    service.nativeIds = {}
    service.liveRevision++
    service.liveDeadlines = Object.create(null)
    service.tagMap.clear()
    service.liveTags.clear()
    service.osdTimer.stop()
    service.osd = null
    service.syncPopup()
  }

  function clearHistoryWithUndo(records) {
    const ids = new Set(records.map(record => record.id))
    const removed = service.history.filter(record => ids.has(record.id))
    if (removed.length === 0)
      return
    service.clearedHistory = removed.map(record => Object.assign(service.sanitizeRecord(record), { actions: [] }))
    service.dismissRecords(removed)
    service.clearUndoTimer.restart()
  }

  function undoClearHistory() {
    const ids = new Set(service.history.map(record => record.id))
    const restored = service.clearedHistory.filter(record => !ids.has(record.id))
    service.clearedHistory = []
    service.clearUndoTimer.stop()
    if (restored.length === 0)
      return
    service.history = service.history.concat(restored).sort((a, b) => b.time - a.time).slice(0, service.historyLimit)
    service.historyGroups = service.groupHistory(service.history)
    service.saveHistory()
  }

  function setNotificationSoundsMuted(enabled) {
    service.notificationSoundsMuted = enabled
    settings.notificationSoundsMuted = enabled
  }

  function setDoNotDisturb(enabled) {
    if (service.dndScheduleEnabled) {
      const date = new Date()
      settings.dndOverrideEnabled = enabled
      settings.dndOverrideUntil = service.nextDndBoundary(date)
    }
    settings.doNotDisturb = enabled
    service.applyDoNotDisturb(enabled)
    service.refreshDndSchedule()
  }

  function applyDoNotDisturb(enabled) {
    if (service.doNotDisturb === enabled)
      return
    service.doNotDisturb = enabled
    if (enabled)
      service.suppressDndRecords()
    service.syncPopup()
  }

  function formatScheduleTime(minutes) {
    return String(Math.floor(minutes / 60)).padStart(2, "0") + ":" + String(minutes % 60).padStart(2, "0")
  }

  function setDndSchedule(enabled, start, end, days) {
    if (typeof enabled !== "boolean" || !Number.isInteger(start) || !Number.isInteger(end)
        || start < 0 || start >= 1440 || end < 0 || end >= 1440
        || start === end || ![127, 31, 96].includes(days)) {
      service.dndScheduleError = "Choose different start and end times in 24-hour format."
      return false
    }
    // Disabling automation leaves the current DND state under manual control.
    const current = service.doNotDisturb
    settings.dndScheduleEnabled = enabled
    settings.dndStartMinutes = start
    settings.dndEndMinutes = end
    settings.dndScheduleDays = days
    settings.dndOverrideUntil = 0
    if (!enabled)
      settings.doNotDisturb = current
    service.dndScheduleError = ""
    service.refreshDndSchedule()
    return true
  }

  function dndIntervals(date, lastOffset) {
    const intervals = []
    if (!service.dndScheduleEnabled || service.dndStartMinutes === service.dndEndMinutes)
      return intervals
    const start = service.dndStartMinutes
    const end = service.dndEndMinutes
    const year = date.getFullYear()
    const month = date.getMonth()
    const day = date.getDate()
    const today = date.getDay()
    // Only overnight schedules can still be active from the previous day.
    for (let offset = end < start ? -1 : 0; offset <= lastOffset; offset++) {
      const weekday = (today + offset + 6) % 7
      if (!(service.dndScheduleDays & (1 << weekday)))
        continue
      // Local calendar dates handle DST and overnight intervals without assuming 24-hour days.
      const from = new Date(year, month, day + offset, Math.floor(start / 60), start % 60).getTime()
      const to = new Date(year, month, day + offset + (end < start ? 1 : 0), Math.floor(end / 60), end % 60).getTime()
      intervals.push({ start: from, end: to })
      // A manual override needs at most the first future start.
      if (from > date.getTime())
        break
    }
    return intervals
  }

  function nextDndBoundary(date) {
    const now = date.getTime()
    let next = Infinity
    for (const interval of service.dndIntervals(date, 7)) {
      if (interval.start > now)
        next = Math.min(next, interval.start)
      if (interval.end > now)
        next = Math.min(next, interval.end)
    }
    return Number.isFinite(next) ? next : 0
  }

  function refreshDndSchedule(notifyChanges = false) {
    if (!service.preferencesLoaded)
      return
    const date = new Date()
    const now = date.getTime()
    service.scheduledDndActive = service.dndIntervals(date, 0).some(interval => now >= interval.start && now < interval.end)
    const overridden = service.dndScheduleEnabled && settings.dndOverrideUntil > now
    if (!overridden && settings.dndOverrideUntil !== 0)
      settings.dndOverrideUntil = 0
    service.dndScheduleStatus = !service.dndScheduleEnabled ? ""
      : overridden ? "Manual override until " + Qt.formatDateTime(new Date(settings.dndOverrideUntil), "ddd HH:mm")
      : service.scheduledDndActive ? "Quiet hours active" : "Quiet hours inactive"
    const wasEnabled = service.doNotDisturb
    service.applyDoNotDisturb(overridden ? settings.dndOverrideEnabled
      : service.dndScheduleEnabled ? service.scheduledDndActive : settings.doNotDisturb)
    if (notifyChanges && service.dndScheduleEnabled && !overridden && service.doNotDisturb !== wasEnabled)
      service.showOsd("Quiet hours", 0, service.doNotDisturb ? "bell-off" : "bell",
        service.doNotDisturb ? "Do Not Disturb on" : "Do Not Disturb off")
  }

  function setHovered(id, enabled) {
    service.setRecordsHovered([{ id }], enabled)
  }

  function setRecordsHovered(records, enabled) {
    // A stack enters or leaves together. Publish one snapshot and keep only
    // protected IDs, even when dismissed cards are still animating out.
    let hovered = null
    const now = Date.now()
    for (const { id } of records) {
      if (!!service.hovered[id] === enabled || (enabled && !service.live[id]))
        continue
      if (!hovered)
        hovered = Object.assign({}, service.hovered)
      if (enabled) {
        hovered[id] = true
        continue
      }
      delete hovered[id]
      const notification = service.live[id]
      if (!notification || !(service.liveDeadlines[id] > 0))
        continue
      const duration = notification.expireTimeout > 0
        ? notification.expireTimeout : service.popupDurationSeconds > 0
          ? service.popupDurationSeconds * 1000 : 5000
      const deadline = now + Math.min(5000, duration)
      service.liveDeadlines[id] = deadline
      const record = service.history.find(entry => entry.id === id)
      if (record)
        record.expiresAt = deadline
    }
    if (hovered)
      service.hovered = hovered
  }

  function activateRecord(id) {
    if (service.activationPendingId !== null)
      return false
    service.activationErrorId = id
    service.activationError = ""
    const notification = service.live[id]
    const record = service.history.find(entry => entry.id === id)
    if (service.openGithubReview && service.openGithubReview(record))
      return true

    if (notification) {
      for (let index = 0; index < notification.actions.length; index++) {
        const action = notification.actions[index]
        if (action.identifier === "default") {
          try {
            action.invoke()
            return true
          } catch (error) {
            service.activationError = "This notification's action is no longer available."
            return false
          }
        }
      }
    }

    if (service.focusRecord(record))
      return true
    service.activationError = "No application is available to open this notification."
    return false
  }

  function canActivate(record) {
    void service.liveRevision
    if (!record)
      return false
    const notification = service.live[record.id]
    return service.isGithubReview(record)
      || Boolean(notification && notification.actions.some(action => action.identifier === "default"))
      || service.focusCommand(record).length > 0
  }

  function launchActivation(record, command) {
    if (service.activationPendingId !== null)
      return false
    service.activationPendingId = record.id
    service.activationErrorId = record.id
    service.activationError = ""
    service.activationOutput = ""
    service.windowFocus.command = ["timeout", "8"].concat(command)
    service.activationTimer.restart()
    if (command[1] === "helper" && command[2] === "focus" && service.focusAction?.run(command.slice(1), 8))
      return true
    service.windowFocus.running = true
    return true
  }

  function finishActivation(exitCode, exitStatus) {
    if (service.activationPendingId === null)
      return
    service.activationTimer.stop()
    let succeeded = exitCode === 0 && exitStatus === 0
    const command = service.windowFocus.command[2]
    if (succeeded && command === "i3-msg") {
      try {
        const results = JSON.parse(service.activationOutput)
        succeeded = Array.isArray(results) && results.length > 0 && results.every(result => result.success === true)
      } catch (error) { succeeded = false }
    } else if (succeeded && command === "hyprctl") {
      succeeded = service.activationOutput.trim() === "ok"
    }
    service.activationErrorId = service.activationPendingId
    service.activationPendingId = null
    service.activationError = service.activationError || (succeeded ? "" : "Could not open the application. It may no longer be running.")
  }

  function isGithubReview(record) {
    return String(record && record.githubReviewUrl || "").startsWith("https://github.com/")
  }

  function isGithubReviewSeen(record) {
    void service.githubSeenRevision
    return service.isGithubReview(record) && !!service.githubSeenIds[String(record.id)]
  }

  function markGithubReviewSeen(id) {
    const key = String(id || "")
    if (!key || service.githubSeenIds[key])
      return
    service.githubSeenIds[key] = true
    service.githubSeenRevision++
    settings.githubSeenJson = JSON.stringify(Object.keys(service.githubSeenIds))
  }

  function openGithubReview(record) {
    if (!service.isGithubReview(record))
      return false

    return service.launchActivation(record, ["xdg-open", record.githubReviewUrl])
  }

  function focusRecord(record) {
    const command = service.focusCommand(record)
    if (command.length === 0)
      return false

    return service.launchActivation(record, command)
  }

  function focusCommand(record) {
    if (!record)
      return []

    const entryId = String(record.desktopEntry || "")
    const entry = entryId && (DesktopEntries.byId(entryId) || DesktopEntries.byId(entryId.replace(/\.desktop$/, "")))
    const namedApp = DesktopEntries.heuristicLookup(record.appName)
    const startupClass = String((entry || namedApp || {}).startupClass || "")
    if (!startupClass)
      return []

    if (Quickshell.env("QS_BACKEND") === "rust"
        && (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || Quickshell.env("I3SOCK")))
      return [Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "focus",
        service.isTeamsNotification(record) ? "teams" : "class", startupClass]

    const escapedClass = startupClass.replace(/[\\^$.*+?()[\]{}|]/g, "\\$&")
    const target = service.isTeamsNotification(record)
      ? "title:^(.*Microsoft Teams.*)$"
      : "class:^(" + escapedClass + ")$"
    if (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE"))
      return ["hyprctl", "dispatch", "focuswindow", target]
    if (Quickshell.env("I3SOCK"))
      return ["i3-msg", service.isTeamsNotification(record)
        ? "[title=\"^(?i).*Microsoft Teams.*$\"] focus"
        : "[class=\"^(?i)" + escapedClass + "$\"] focus"]
    return []
  }

  function invokeAction(recordId, index) {
    if (service.activationPendingId !== null)
      return false
    service.activationErrorId = recordId
    service.activationError = ""
    const notification = service.live[recordId]
    const record = service.history.find(entry => entry.id === recordId)
    const action = record && (record.actions || []).find(entry => entry.sourceIndex === index)
    if (action && action.identifier === "lower-profile") {
      if (service.profileAction?.running) return false
      if (service.profileAction?.run(["battery", "lower-profile"], 8)) {
        service.dismissRecord(recordId)
        return true
      }
      service.lowerPowerProfile.command = Quickshell.env("QS_BACKEND") === "rust"
        ? [Quickshell.shellPath("backend/target/release/qs-backend"), "battery", "lower-profile"]
        : [Quickshell.env("HOME") + "/dotfiles/linux/config/quickshell/scripts/battery", "lower-profile"]
      service.lowerPowerProfile.startDetached()
      service.dismissRecord(recordId)
      return true
    }

    if (notification && index >= 0 && index < notification.actions.length) {
      try {
        service.focusRecord(record)
        notification.actions[index].invoke()
        service.dismissRecord(recordId)
        return true
      } catch (error) {
        service.activationError = "This notification's action is no longer available."
        return false
      }
    }
    service.activationError = "This notification's action is no longer available."
    return false
  }

  function timeAgo(record) {
    if (!record)
      return ""

    const seconds = Math.floor(Math.max(0, service.now / 1000 - record.time))
    if (seconds < 60)
      return "now"
    if (seconds < 3600)
      return Math.floor(seconds / 60) + "m"
    if (seconds < 86400)
      return Math.floor(seconds / 3600) + "h"
    if (seconds < 604800)
      return Math.floor(seconds / 86400) + "d"
    return Math.floor(seconds / 604800) + "w"
  }

  function exactTime(record) {
    if (!record || !Number.isFinite(record.time))
      return ""
    return Qt.formatDateTime(new Date(record.time * 1000), "yyyy-MM-dd HH:mm:ss") + " (local time)"
  }

  function lucideIcon(record) {
    const name = String(record.appName).toLowerCase()
    const mappings = [
      [["github"], "message-square-quote"],
      [["telegram desktop", "discord", "slack", "whatsapp"], "message-square"],
      [["kitty"], "monitor"],
      [["flameshot"], "camera"],
      [["gpg", "key"], "key"],
      [["printer", "cups"], "printer"],
      [["bluetooth"], "bluetooth"],
      [["networkmanager"], "globe"]
    ]
    for (const mapping of mappings) {
      if (mapping[0].some(entry => name.includes(entry)))
        return mapping[1]
    }
    return "bell"
  }

  function isBrowserIcon(icon) {
    const name = String(icon || "").toLowerCase()
    return ["brave", "chromium", "firefox", "google-chrome", "google.chrome", "microsoft-edge", "microsoft.edge"].some(browser => name.includes(browser))
  }

  function isTeamsNotification(record) {
    const appName = String(record.appName || "")
    const desktopEntry = String(record.desktopEntry || "")
    const body = String(record.body || "")
    return /microsoft teams|teams\.microsoft/i.test(appName)
      || /(?:^|\n)teams(?:\.cloud)?\.microsoft(?:\.com)?(?:\n|$)/i.test(body)
      || (/teams/i.test(desktopEntry) && service.isBrowserIcon(record.appIcon))
  }

  function isTeamsUrgent(record) {
    const hints = record.hints || {}
    const priority = String(hints["teams-priority"] || hints.priority || "")
    const text = String(record.summary || "") + "\n" + String(record.body || "")
    return /^(?:urgent|high[- ]priority)$/i.test(priority)
      || /(?:^|\b)(?:urgent message|priority message|high[- ]priority)\b/i.test(text)
      || /\bincoming (?:audio |video )?call\b/i.test(text)
  }

  function displayBody(record) {
    const body = String(record && record.body || "")
    const isBrowser = record && (record.browserNotification
      || service.isBrowserIcon(record.appIcon) || service.isBrowserIcon(record.appName))
    if (!record || (!isBrowser && !service.isTeamsNotification(record)))
      return body

    // Chromium prefixes web notifications with their origin on a separate line.
    // Keep recognizing Teams after its temporary browser icon is stripped from
    // persisted history records. Personal messages use one newline.
    return body.replace(/^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)+[ \t]*(?:\r?\n[ \t]*)+/i, "")
  }

  function isEphemeralSource(source) {
    // Chromium-family browsers park web-notification icons in temporary
    // scoped_dir/.org.chromium directories that are deleted once the
    // notification closes; loading them again (e.g. from history) fails.
    return /(?:\.scoped_dir\.|\.org\.chromium\.)/i.test(String(source || ""))
  }

  function isLiveOnlySource(source) {
    // The notification server keeps these in-memory pixmaps only while the
    // notification is alive; a history record that reuses the same URL renders
    // a broken image once the notification is gone.
    return /^image:\/\/qsimage\//i.test(String(source || ""))
  }

  function usableSource(record, source) {
    if (service.isLiveOnlySource(source)) {
      // Only server-owned pixmaps depend on native notification lifetime.
      void service.liveRevision
      if (!service.live[record.id])
        return ""
    }
    return service.resolveIcon(source)
  }

  function requestIconFile(name) {
    const key = String(name)
    if (!key || service.iconFileCache.has(key) || service.iconFilePending.has(key)
        || service.iconFilePending.size >= service.iconCacheLimit)
      return
    service.iconFilePending.add(key)
    if (service.iconFilePending.size === 1) {
      // Keep channel state and request IDs out of the calling icon binding.
      if (service.backend?.enabled) Qt.callLater(service.startIconLookup)
      else service.startIconLookup()
    }
  }

  function startIconLookup(fallback = false) {
    const name = service.iconFilePending.values().next().value
    if (!name)
      return
    if (!fallback && service.backend?.enabled) {
      service.iconChannel.active = true
      service.iconChannel.start()
      if (service.iconChannel.request({ id: ++service.iconRequestId, name })) {
        service.iconTimeout.restart()
        return
      }
    }
    if (fallback) service.iconTimeout.stop()
    service.iconFileResolver.command = Quickshell.env("QS_BACKEND") === "rust"
      ? ["timeout", "3", Quickshell.shellPath("backend/target/release/qs-backend"), "helper", "icon", name]
      : ["timeout", "--kill-after=1s", "3s", "sh", "-c", service.iconLookupScript, "icons", name]
    service.iconFileResolver.running = true
  }

  function finishIconLookup() {
    const name = service.iconFilePending.values().next().value
    if (!name) return
    const path = service.iconFileLastLine.trim()
    const cache = service.iconFileCache
    if (cache.size >= service.iconCacheLimit)
      cache.delete(cache.keys().next().value)
    cache.set(name, path ? "file://" + path : "")
    service.iconFilePending.delete(name)
    if (service.iconFilePending.size)
      service.startIconLookup()
    service.iconRevision++
  }

  function sanitizeRecord(record) {
    const clean = {}
    const keys = Object.keys(record)
    for (let index = 0; index < keys.length; index++)
      clean[keys[index]] = record[keys[index]]
    // Never reconnect saved history to a future native notification with this ID.
    delete clean.nativeId
    clean.appIcon = service.isLiveOnlySource(clean.appIcon) || service.isEphemeralSource(clean.appIcon) ? "" : clean.appIcon
    clean.image = service.isLiveOnlySource(clean.image) || service.isEphemeralSource(clean.image) ? "" : clean.image
    return clean
  }

  function resolveIcon(icon) {
    const source = String(icon || "")
    if (!source)
      return ""
    if (service.isEphemeralSource(source))
      return ""
    if (/^(file|image|qrc):/.test(source) || source.startsWith("/"))
      return source
    if (service.iconFileCache.has(source))
      return service.iconFileCache.get(source)
    const themed = Quickshell.iconPath(source, true)
    if (themed)
      return themed
    // Subscribe only while this binding needs an unresolved file lookup.
    void service.iconRevision
    service.requestIconFile(source)
    return ""
  }

  function desktopEntryIcon(desktopEntry) {
    const entryId = String(desktopEntry || "")
    if (!entryId)
      return ""

    const entry = DesktopEntries.byId(entryId) || DesktopEntries.byId(entryId.replace(/\.desktop$/, ""))
    return entry ? service.resolveIcon(entry.icon) : ""
  }

  function iconDescriptor(source) {
    const path = source.startsWith("image://icon/") ? source.slice("image://icon/".length) : source
    const url = path.startsWith("/") ? "file://" + path : path
    const lucideDirectory = "file://" + Quickshell.env("HOME") + "/dotfiles/linux/config/lucide/svg/"
    if (url.startsWith(lucideDirectory)) {
      const filename = url.slice(lucideDirectory.length)
      // Only our own monochrome assets should use the theme's foreground color.
      if (/^[a-z0-9-]+\.svg$/.test(filename))
        return { kind: "lucide", source: filename.slice(0, -4) }
    }
    return { kind: "image", source: source }
  }

  function systemIcon(record) {
    if (record.appName === "Firmware")
      return "microchip"
    if (record.appName !== "System")
      return ""
    const tags = {
      "battery-charging": "battery-charging",
      "battery-critical": "battery-warning",
      "battery-low": "battery-low"
    }
    const summaries = {
      "Charging started": "battery-charging",
      "Battery critical": "battery-warning",
      "Battery low": "battery-low",
      "Battery": "battery",
      "Microphone": "mic-audio-lines",
      "Bluetooth device connected": "bluetooth-connected"
    }
    return Object.prototype.hasOwnProperty.call(tags, record.tag) ? tags[record.tag]
      : Object.prototype.hasOwnProperty.call(summaries, record.summary) ? summaries[record.summary] : ""
  }

  function iconFor(record) {
    if (!record)
      return { kind: "lucide", source: "bell" }

    if (service.isTeamsNotification(record))
      return { kind: "image", source: "file://" + Quickshell.env("HOME") + "/dotfiles/linux/config/quickshell/assets/teams.svg" }

    const appIcon = service.usableSource(record, record.appIcon)
    if (appIcon && !service.isBrowserIcon(record.appIcon))
      return service.iconDescriptor(appIcon)
    const image = service.usableSource(record, record.image)
    if (image)
      return service.iconDescriptor(image)

    const systemIcon = service.systemIcon(record)
    if (systemIcon)
      return { kind: "lucide", source: systemIcon }

    const desktopIcon = service.desktopEntryIcon(record.desktopEntry)
    if (desktopIcon)
      return service.iconDescriptor(desktopIcon)
    const namedApp = DesktopEntries.heuristicLookup(record.appName)
    const namedAppIcon = namedApp ? service.resolveIcon(namedApp.icon) : ""
    if (namedAppIcon)
      return service.iconDescriptor(namedAppIcon)
    if (appIcon)
      return service.iconDescriptor(appIcon)

    return { kind: "lucide", source: service.lucideIcon(record) }
  }
}

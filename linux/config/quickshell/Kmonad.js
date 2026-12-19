function parse(text) {
  try { return JSON.parse(text) } catch (_) { return null }
}

function readable(value) {
  const text = String(value || "unknown").replace(/_/g, " ")
  return text.charAt(0).toUpperCase() + text.slice(1)
}

function deviceName(device) {
  // The kernel's translated AT interface doesn't establish whether the keyboard is built in.
  if (device.display_name === "AT Translated Set 2 keyboard" && device.vendor === "0001" && device.product === "0001")
    return "PS/2 keyboard"
  return device.display_name || "Unnamed keyboard"
}

function renamed(names, id, text) {
  const next = Object.assign(Object.create(null), names)
  const name = text.trim()
  if (name) next[id] = name
  else delete next[id]
  return next
}

// A retry or manager reconnect isn't a recovery. Re-arm after a confirmed
// healthy mapping, an explicit disable, or removal from the inventory.
function failures(previous, rows) {
  const ids = []
  const added = []
  for (const row of rows) {
    if (!row.mapping || row.enabled === false || row.active) continue
    const known = previous?.includes(row.id)
    if (known || row.warning) ids.push(row.id)
    if (previous && !known && row.warning) added.push(row.name)
  }
  return { ids, added }
}

function failureMessage(names) {
  const label = names.slice(0, 3).join(", ").replace(/[\r\n]/g, " ")
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
  return label + (names.length > 3 ? ` and ${names.length - 3} more` : "")
    + "\nCheck Keyboard & pointer in System Settings."
}

function deviceDetails(device) {
  return [
    ["System name", device.display_name],
    ["Vendor ID", device.vendor],
    ["Product ID", device.product],
    ["Identity", device.identity_stability === "topology" ? "Connection location"
      : device.identity_stability && readable(device.identity_stability)],
    ["Connection", device.availability && readable(device.availability)],
    ["Device ID", device.id]
  ].filter(pair => pair[1])
}

function rows(snapshot) {
  const cursor = snapshot?.event_cursor
  if (!cursor?.server_id || !Number.isSafeInteger(cursor.event_id)
      || typeof snapshot.health?.healthy !== "boolean"
      || !Array.isArray(snapshot.devices) || !Array.isArray(snapshot.configurations))
    return null
  const result = []
  const ids = new Set()
  for (const item of [...snapshot.devices, ...snapshot.configurations]) {
    if (typeof item?.id !== "string" || !item.id || ids.has(item.id)) return null
    ids.add(item.id)
  }
  const devices = new Set()
  for (const device of snapshot.devices) {
    if (device.role === "manager_output") continue
    devices.add(device.id)
    const connected = device.availability === "connected"
    const conflict = device.runtime_conflict || device.availability === "conflicting"
    const mapped = snapshot.configurations.some(c => c.device_id === device.id)
    const warning = conflict || device.availability === "inaccessible"
    result.push({ id: device.id, name: deviceName(device), details: deviceDetails(device), connected, warning,
      locationBased: device.identity_stability === "topology",
      disconnected: device.availability === "disconnected",
      detail: [conflict ? "Device conflict" : !connected && readable(device.availability),
        warning && device.reason, connected && !mapped && "No mapping assigned"].filter(Boolean).join(" · "),
      identify: connected && !conflict })
  }
  for (const config of snapshot.configurations) {
    const runtime = config.runtime
    const parent = devices.has(config.device_id) ? config.device_id : ""
    const phase = runtime?.phase
    const warning = phase === "failed" || (phase === "running" && runtime.healthy === false)
    const active = phase === "running" && runtime.healthy === true
    const status = warning ? "Needs attention" : active ? "Active"
      : config.enabled === false ? "Disabled" : phase === "discovered"
        ? (parent ? "Waiting for activation" : "Waiting") : readable(phase)
    const row = { id: config.id, parent, mapping: true, name: config.name || config.id,
      ownership: readable(config.ownership), status, active, warning,
      detail: [!parent && "No matching keyboard detected",
        !active && phase !== "discovered" && phase !== "disabled" && runtime?.reason]
        .filter(Boolean).join(" · "),
      enabled: config.enabled, revision: config.desired_revision,
      managed: config.ownership === "managed" && typeof config.enabled === "boolean"
        && Number.isSafeInteger(config.desired_revision) && config.desired_revision > 0 }
    result.push(row)
  }
  return result
}

function groups(rows, previous) {
  const byId = Object.create(null)
  const children = Object.create(null)
  for (const row of rows) {
    byId[row.id] = row
    if (row.parent) {
      if (!children[row.parent]) children[row.parent] = []
      children[row.parent].push(row.id)
    }
  }
  const order = previous.filter(id => byId[id])
  for (const row of rows)
    if (!row.mapping && !order.includes(row.id)) order.push(row.id)
  const main = []
  const offline = []
  const unmatched = rows.filter(row => row.mapping && !row.parent).map(row => row.id)
  let count = 0
  let attention = false
  for (const id of order) {
    const mappings = children[id] || []
    if (byId[id].disconnected) {
      count++
      offline.push(id, ...mappings)
      if (byId[id].warning || mappings.some(key => byId[key].warning)) attention = true
    } else main.push(id, ...mappings)
  }
  return { byId, order, main: main.concat(unmatched), firstUnmatched: unmatched[0] || "",
    offline, count, attention }
}

// Move surviving delegates rather than resetting keyboard focus on each event.
function reconcile(model, ids) {
  for (let i = 0; i < ids.length; ++i) {
    if (i < model.count && model.get(i).uid === ids[i]) continue
    let j = i + 1
    while (j < model.count && model.get(j).uid !== ids[i]) ++j
    if (j < model.count) model.move(j, i, 1)
    else model.insert(i, { uid: ids[i] })
  }
  if (model.count > ids.length) model.remove(ids.length, model.count - ids.length)
}

function summary(rows) {
  const connected = rows.filter(row => row.connected).length
  const active = rows.filter(row => row.active).length
  const failures = rows.filter(row => row.mapping && row.warning).length
  const counts = `${connected} connected · ${active} active mapping${active === 1 ? "" : "s"}`
  return failures ? `${failures} mapping error${failures === 1 ? "" : "s"} · ${active} active` : counts
}

function diagnostics(report) {
  if (!Array.isArray(report?.checks) || !report.checks.length)
    return { summary: "Diagnostics unavailable", issues: [] }
  const issues = report.checks.filter(check => check?.summary && check.severity !== "ok").map(check => {
    if (check.reason_code !== "runtime_waiting_for_device") return check
    const match = /^Input (.+): input device is disconnected$/.exec(check.summary)
    return { severity: check.severity, summary: match ? match[1] : check.summary,
      remediation: "Connect the keyboard to activate this mapping.",
      technical: [check.summary, check.remediation].filter(Boolean).join("\n") }
  })
  const waiting = issues.filter(check => check.severity === "temporary").length
  const failed = issues.length - waiting
  const passed = report.checks.length - issues.length
  const text = report.checks.filter(check => check?.summary).map(check => {
    const line = `[${check.severity}] ${check.summary}`
    return check.severity !== "ok" && check.remediation ? line + "\n  " + check.remediation : line
  }).join("\n")
  return { text: text ? "KMonad Device Manager diagnostics\n" + text : "",
    issues: issues.sort((a, b) => Number(a.severity === "temporary") - Number(b.severity === "temporary")),
    summary: [failed && `${failed} ${failed === 1 ? "needs" : "need"} attention`, waiting && `${waiting} waiting`,
      passed && `${passed} passed`].filter(Boolean).join(" · ") }
}

function recoveryAction(output, reachable) {
  const fields = output.trim().split("\n")
  if (!fields.includes("LoadState=loaded") || !fields.includes("CanStart=yes")) return ""
  if (fields.includes("ActiveState=active") && fields.includes("CanStop=yes")) return "restart"
  if (!reachable && (fields.includes("ActiveState=inactive") || fields.includes("ActiveState=failed")))
    return "start"
  return ""
}

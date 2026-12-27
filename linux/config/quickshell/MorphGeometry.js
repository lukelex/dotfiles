.pragma library

function ramp(value, start, end) {
  return Math.max(0, Math.min(1, (value - start) / (end - start)))
}

// Work outwards from either neck edge. When the edge is cramped, the two
// cubics meet with a sloped tangent instead of squeezing in a horizontal line.
// A negative span is valid: the padded trigger can overhang the body.
function shoulder(neck, edge, direction, rise, drop, reach) {
  const span = (edge - neck) * direction
  const ratio = Math.min(1, span / (reach + drop || 1))
  const bend = reach * ratio
  const corner = drop * ratio
  // Keep the incoming and outgoing tangents parallel even if the vertical
  // space above the body is shorter than the desired shoulder width.
  const slope = (1 - Math.max(0, ratio)) * Math.min(1, rise / (reach || 1)) * 0.4
  const join = neck + direction * bend
  const turn = edge - direction * corner
  return {
    neck, edge, join, turn,
    intoJoin: join - direction * bend * 0.55,
    aboveJoin: reach * slope,
    outOfTurn: turn + direction * corner * 0.55,
    belowTurn: drop * slope
  }
}

// Invert the monotone shoulder cubic in MorphContour for an X11 mask row.
function shoulderX(frame, side, y) {
  const depth = frame.top - y
  if (depth >= frame.rise) return side.neck
  if (depth <= 0) return side.join
  let lo = 0, hi = 1
  for (let i = 0; i < 10; i++) {
    const t = (lo + hi) / 2, u = 1 - t
    const above = frame.rise * u * u * (u + 1.35 * t) + 3 * u * t * t * side.aboveJoin
    if (above > depth) lo = t
    else hi = t
  }
  return side.neck + hi * hi * (3 * (1 - hi) * (side.intoJoin - side.neck)
    + hi * (side.join - side.neck))
}

// All coordinates are popup-local logical pixels. Keep the path on the
// inside of its window, including the half stroke outside its centerline.
function frame(trigger, body, progress, radius, reach, stroke, capRadius = 10) {
  const inset = stroke / 2
  const half = Math.min(trigger.width, trigger.height) / 2
  const cap = Math.max(0, Math.min(capRadius, half) - inset)
  const capTop = trigger.y + inset
  const capBottom = trigger.y + trigger.height - inset
  const nL = trigger.x + inset
  const nR = trigger.x + trigger.width - inset
  const neck = 1 - Math.pow(1 - ramp(progress, 0, 0.42), 3)
  const spread = 1 - Math.pow(1 - ramp(progress, 0.12, 0.76), 3)
  const depth = 1 - Math.pow(1 - ramp(progress, 0.08, 1), 3)
  const top = capBottom - cap + (body.y + inset - capBottom + cap) * neck
  const left = nL + (body.x + inset - nL) * spread
  const right = nR + (body.x + body.width - inset - nR) * spread
  const height = cap + (Math.max(0, body.height - stroke) - cap) * depth
  // Keep the shoulders tied to the icon bounds, independent of corner radius.
  const rise = Math.min(reach * spread, Math.max(0, top - capBottom + (half - inset) * 0.32 * spread))
  const r = Math.max(0, Math.min(radius - inset, (right - left) / 2, height / 2))
  const drop = r * spread
  const bottomRadius = Math.min(height - drop, cap + (r - cap) * spread)
  const width = reach * spread
  return {
    capTop, cap, top, bottom: top + height, rise, drop, bottomRadius,
    left: shoulder(nL, left, -1, rise, drop, width),
    right: shoulder(nR, right, 1, rise, drop, width)
  }
}

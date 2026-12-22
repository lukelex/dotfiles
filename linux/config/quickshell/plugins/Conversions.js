.pragma library

// Each scale converts to a shared base within its dimension. Temperatures
// also have an offset, applied after scaling to degrees Celsius.
const units = new Map()
function add(kind, names, scale, offset = 0) {
  const aliases = names.split(" ")
  const unit = { kind, label: aliases[0], scale, offset }
  for (const alias of aliases) units.set(alias.toLowerCase(), unit)
}

add("length", "mm millimeter millimeters millimetre millimetres", .001)
add("length", "cm centimeter centimeters centimetre centimetres", .01)
add("length", "m meter meters metre metres", 1)
add("length", "km kilometer kilometers kilometre kilometres", 1000)
add("length", "in inch inches", .0254)
add("length", "ft foot feet", .3048)
add("length", "yd yard yards", .9144)
add("length", "mi mile miles", 1609.344)
add("mass", "mg milligram milligrams", .001)
add("mass", "g gram grams", 1)
add("mass", "kg kilogram kilograms", 1000)
add("mass", "oz ounce ounces", 28.349523125)
add("mass", "lb lbs pound pounds", 453.59237)
add("volume", "mL milliliter milliliters millilitre millilitres", .001)
add("volume", "L liter liters litre litres", 1)
add("volume", "gal gallon gallons", 3.785411784)
add("volume", "cup cups", .2365882365)
add("volume", "floz", .0295735295625)
add("speed", "km/h kph kmh", 1)
add("speed", "mph", 1.609344)
add("speed", "m/s mps", 3.6)
add("speed", "kn knot knots", 1.852)
add("temperature", "°C c celsius", 1)
add("temperature", "°F f fahrenheit", 5 / 9, -32 * 5 / 9)
add("temperature", "K kelvin", 1, -273.15)
add("time", "ms millisecond milliseconds", .001)
add("time", "s sec second seconds", 1)
add("time", "min minute minutes", 60)
add("time", "h hr hour hours", 3600)
add("time", "d day days", 86400)
add("data", "B byte bytes", 1)
add("data", "bit bits", .125)
for (const [i, prefix] of ["k", "M", "G", "T"].entries()) {
  add("data", prefix + "B", Math.pow(1000, i + 1))
  add("data", prefix.toUpperCase() + "iB", Math.pow(1024, i + 1))
}

function convert(text) {
  const match = text.trim().toLowerCase().match(/^([+-]?(?:\d+\.?\d*|\.\d+)(?:e[+-]?\d+)?)\s*([a-z°/]+)(?:\s+(?:to|in)\s+|\s*->\s*)([a-z°/]+)$/)
  if (!match) return {}
  const from = units.get(match[2])
  const to = units.get(match[3])
  if (!from || !to) return { error: "Unknown unit" }
  if (from.kind !== to.kind) return { error: "These units measure different quantities" }
  const base = Number(match[1]) * from.scale + from.offset
  const result = (base - to.offset) / to.scale
  if (!Number.isFinite(result)) return { error: "Value out of range" }
  return { value: Number(result.toPrecision(12)) + " " + to.label }
}

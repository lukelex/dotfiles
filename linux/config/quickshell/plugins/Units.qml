import QtQml
import "Conversions.js" as Units

PickerPlugin {
  id: converter
  name: "Units"
  keyword: "unit"
  globalSearch: true
  matchesGlobal: text => /\d/.test(text) && /(\b(to|in)\b|->)/i.test(text)
  description: "Convert measurements, temperature, time and data"
  icon: "arrow-left-right"
  signal copyRequested(string text)
  query: (text, respond) => {
    const result = Units.convert(text)
    if (result.error) return respond([], result.error, true)
    if (!result.value) return respond([], "Try 180 cm to ft or 72 F to C")
    respond([{ name: result.value, detail: "Enter to copy · Tab to convert again",
      symbol: "copy", completion: result.value + " to ", confidence: "high" }])
  }
  activate: row => converter.copyRequested(row.name)
}

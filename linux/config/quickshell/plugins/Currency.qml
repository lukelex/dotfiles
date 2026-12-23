import QtQml

PickerPlugin {
  id: currency
  name: "Currency conversion"
  keyword: "fx"
  globalSearch: true
  readonly property var conversion: /^([+-]?(?:\d+(?:\.\d*)?|\.\d+))?\s*([a-z]{3})\s*(?:to|in|->)\s*([a-z]{3})$/i
  matchesGlobal: text => currency.conversion.test(text)
  description: "Convert currencies using daily rates, e.g. 100 USD to EUR"
  icon: "arrow-left-right"
  required property var lookup
  property var table: null
  property double expires: 0
  signal copyRequested(string text)

  query: (text, respond) => {
    const match = text.trim().match(currency.conversion)
    if (!match) return respond([], "Try 100 USD to EUR or GBP to DKK")
    const amount = Number(match[1] ?? 1)
    const from = match[2].toUpperCase()
    const to = match[3].toUpperCase()
    function convert(table) {
      const source = table.rates[from]
      const target = table.rates[to]
      if (!source || !target)
        return respond([], "No exchange rate for " + (!source ? from : to), true)
      const value = amount * (target / source)
      if (!Number.isFinite(value)) return respond([], "Amount out of range", true)
      const name = Number(value.toPrecision(10)) + " " + to
      respond([{ name, detail: "Frankfurter · " + table.date + " · Enter to copy",
        symbol: "copy", completion: name + " to ", confidence: "high" }])
    }
    if (Date.now() < currency.expires) return convert(currency.table)
    return currency.lookup.request("", result => {
      if (!result?.rates || !result.date) return respond([], "Exchange rates unavailable", true)
      currency.table = result
      currency.expires = Date.now() + 3600000
      convert(result)
    })
  }
  activate: row => currency.copyRequested(row.name)
}

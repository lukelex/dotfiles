import QtQml
import "Arithmetic.js" as Arithmetic

PickerPlugin {
  id: calculator
  name: "Calculator"
  keyword: "calc"
  aliases: ["="]
  description: "Calculate an expression and copy the result"
  icon: "calculator"
  signal copyRequested(string text)

  query: (text, respond) => {
    const result = Arithmetic.evaluate(text)
    if (result.error) respond([], result.error, true)
    else if (!result.value) respond([], text ? "" : "Try (125 + 75) * 1.15")
    else respond([{
      name: result.value, detail: "Enter to copy · Tab to continue",
      symbol: "copy", value: result.value, completion: result.value
    }])
  }
  activate: result => calculator.copyRequested(result.value)
}

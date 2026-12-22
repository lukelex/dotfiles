import QtQml

PickerPlugin {
  id: plugin
  required property bool research
  name: research ? "Web research" : "Ask AI"
  icon: research ? "globe" : "sparkles"
  keyword: research ? "ask" : "ai"
  description: research ? "Answer with web sources" : "Ask a general question"
  signal submit(string question, bool search, string delivery)
  query: (text, respond) => {
    const question = text.trim()
    if (!question) return respond([], plugin.description)
    if (question.length > 8000) return respond([], "Question too long", true)
    respond([{ name: plugin.name, symbol: plugin.icon, value: question,
      detail: "Enter: here · Ctrl+Enter: open tool · Shift+Enter: notify" }])
  }
  activate: (choice, delivery) => plugin.submit(choice.value, plugin.research, delivery)
  keepOpen: true
}

# Picker plugins

**Super+D** opens application search. Type `:` to list plugins, filter by
name or prefix, then press Enter to select a plugin. You can also type a
keyword directly. Only a registered prefix at the start of the input switches
modes. For example, `calc` still searches installed applications. When you
type `calc:` or `=`, the calculator icon replaces the search icon and the
prefix disappears. Press Backspace in the empty field to return to app search.

## Calculator

`calc:` and `=` accept decimals, parentheses, `+`, `-`, `*`, `/`, `^`,
`sqrt`, `abs`, `round`, `floor`, `ceil`, `pi` and `e`. For example, type
`=2^8`, press Tab, and append `/4` to get `64`. Enter or a click copies the
displayed value and closes the picker. Escape dismisses it. Calculations use
JavaScript floating-point numbers, with fractional results rounded to 15
significant digits for display and copying.

## Adding a plugin

Plugins are trusted QML running inside the shell. Put a `PickerPlugin` in this
directory and add one instance to the `PickerRegistry` in
[`ApplicationPicker.qml`](../ApplicationPicker.qml). For example, to implement
`web:` you could create `WebSearch.qml` and register `WebSearch {}`:

```qml
import QtQml

PickerPlugin {
  name: "Web search"
  keyword: "web"
  description: "Search the web in your browser"
  icon: "search"
  query: (text, respond) => {
    if (!text) return respond([], "Enter a search term")
    respond([{ name: text, detail: "Open in browser", symbol: "search", value: text }])
  }
  activate: row => Qt.openUrlExternally("https://duckduckgo.com/?q=" + encodeURIComponent(row.value))
}
```

- Use a lowercase keyword starting with a letter, followed by letters, digits
  or hyphens. The picker adds `:` and matches without regard to case. Optional
  `aliases` are single punctuation characters, like `["="]`. `:` is reserved.
  The first registration wins; a conflicting plugin is skipped in full.
- `query(text, respond)` receives the text after the prefix with leading
  whitespace removed. Keep previews free of side effects. Return one response
  per query: `respond(rows)`, `respond([], "Hint")`, or
  `respond([], "Lookup failed", true)`. Use fresh rows with a string `name`,
  optional `detail`, a Lucide `symbol`, and any data needed for activation.
  Set `completion` to let Tab replace the text after the prefix.
- For asynchronous lookups, return a function that cancels the pending work.
  The picker shows a pending message, calls the cancellation function on input
  changes and dismissal, and ignores late replies. Bound external work with a
  timeout and debounce expensive lookups inside the plugin.
- `activate(row)` receives the selected row after the picker releases focus.
  Capture everything needed in the row since the field has already reset.
  Plugin results never count toward the frequent applications shelf.

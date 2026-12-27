# Picker plugins

**Super+D** opens the frequent application shelf. Type to search apps alongside
calculations (`125 * 1.23`), units (`180 cm to ft`), currencies (`100 USD to EUR`), explicit times (`3pm London`),
settings (`bluetooth`) and session actions (`lock`, `sleep`, `restart`, `power off`,
`sign out`). Reboot, shutdown and logout require a second activation. Escape or
editing the query cancels confirmation. Tab on a result with completion continues
in that plugin's dedicated mode.

![Calculator search](../../../docs/picker/calculator.gif)
![Unit conversion](../../../docs/picker/units.gif)
![Time zones](../../../docs/picker/time-zones.gif)
![Emoji search](../../../docs/picker/emoji.gif)
![AI search](../../../docs/picker/ai.gif)

Type `:` to list plugins, filter by
name or prefix, then press Enter to select a plugin. You can also type a
keyword directly. Only a registered prefix at the start of the input switches
modes. For example, `calc` still searches installed applications. When you
type `calc:` or `=`, the calculator icon replaces the search icon and the
prefix disappears. Press Backspace in the empty field to return to app search.

| Input | Enter or click |
| --- | --- |
| `display: office` | Try a saved display profile, then Keep or Revert in Displays |
| `vpn: united` | Connect or switch NordVPN countries. `vpn: disconnect` disconnects. |
| `clip:` or Super+Ctrl+C | Search clipboard history and put the selection back on the clipboard |
| `file: invoice` | Open a file or folder. Ctrl+Enter opens its containing folder. |
| `define: ephemeral` | Look up English definitions on dictionaryapi.dev, then select one to copy. |
| `base64: hello` or `base64: decode SGVsbG8=` | Copy encoded or decoded UTF-8 text. Use `encode ` to force encoding. |
| `tr: en pt hello` | Translate English to Portuguese with MyMemory, then press Enter to copy. |
| `set: bluetooth` or `set: night light` | Open the page or reveal the control on the current screen |
| `session:` | Lock, suspend, reboot, shut down or log out. Select reboot, shutdown or logout twice to confirm. |
| `wall: mountains sunset` | Apply a wallpaper matching the directory and filename |
| `unicode: right arrow`, `unicode: U+2192` or `unicode: 2192` | Copy → |
| `emoji: rocket` | Copy 🚀 |
| `web: arch wiki` | Search DuckDuckGo in the default browser |
| `ruby: Array` or `rails: ActiveRecord` | Search a local Zeal docset, with symbol suggestions |
| `zeal: Array` | Search across all installed Zeal docsets |
| `unit: 180 cm to ft` | Copy the conversion with its unit; Tab starts another conversion |
| `fx: 100 USD to EUR` or `fx: GBP to DKK` | Copy the converted amount and currency code; Tab continues from the result |
| `tz: Tokyo` | Copy the current date and time in Tokyo |
| `tz: 3pm London` | Copy today's London time converted to local time |
| `tz: 14:00 UTC to New York` | Copy the result in New York, including the date and zone |
| `timer: 15m tea` | Start a countdown with an optional label |
| `rem: in 2h check build` or `rem: tomorrow 9am call home` | Schedule a reminder |
| `timer: cancel` or `rem: cancel` | Cancel the selected item; type after `cancel` to filter by label |
| `ai: explain TCP` | Stream a general answer |
| `ask: latest Firefox release` | Search the web and answer with numbered sources |

`wall:` searches the folder configured in Wallpaper settings, including subfolders.
It uses the offline copy when enabled and available. Choosing an image updates
the shared wallpaper and preserves per-display overrides.

`unicode:` starts with common symbols. Search by words in the Unicode name
(`not equal`, `em dash`) or hexadecimal codepoint (`0x2260`, `U+2014`).

Both ordinary search and `fx:` download [Frankfurter’s daily rates](https://frankfurter.dev/)
for a complete conversion and cache them in memory for one hour. The amount
and currency codes stay local. The amount defaults to 1. Check the rate date
below the result, especially on weekends and holidays.

Unit conversions cover length, mass, US volume, temperature, speed, duration
and data sizes (`MB` is decimal and `MiB` is binary). Time zones use the
system IANA database. An explicit time uses the current date in its source
zone. Select a city or use its full zone name when several match.

Durations accept `d`, `h`, `m`, `s` and combinations such as `1h30m`, up to
365 days. `rem: at 17:30 call home` uses the next occurrence in local time.
Timers and reminders use desktop notifications and respect notification
preferences. Quickshell must be running for delivery. Overdue items are
processed on startup, and a suspended machine checks again within a minute
of waking.

## Zeal documentation

Press **Super+D**, type `ruby: Array`, then press Enter. The first row
searches for exactly what you typed. Use ↓ to select a suggested symbol
instead. Zeal resolves the search and displays the documentation.

Type class and method letters in order. `ruby: arr mp`, `ruby: arrmp`
and `ruby: Array#map` all suggest `Array.map`. `js: arr map` and
`javascript: arr map` match `Array.prototype.map`. Press ↓ then Enter
to open the best match.

Install docsets in Zeal and reload Quickshell to refresh their keywords.
Type `:zeal` to list available prefixes. Existing picker commands take
priority. You can always pass a scoped search through `zeal: ruby:Array`.

## Secondary Options

Press **Ctrl+O**, Menu or Shift+F10 on a result, right-click it, or select
the ellipsis. Use ↑/↓ or Ctrl+K/Ctrl+J to move up/down and Enter to choose
an option. Escape, Backspace or Ctrl+O returns to the original result. Enter on the original
result still performs its default action.

Applications offer desktop actions and copying the desktop ID. Files offer
their path, filename, containing folder, Kitty and Neovim. Clipboard entries
can be pinned or deleted. AI questions can run in the background or open in
OpenCode. Other menus include character code points, search URLs, calculations
with the input, active alarms and shortcuts to related settings.

`display:` shows profiles for the current session. Use Ctrl+O to review a
layout as a draft. Unavailable displays, existing edits and pending trials
open Displays without replacing the layout. Trials revert automatically
unless kept. `vpn:` uses the current NordVPN status and country list. The
Network page opens to show progress and errors. Searching changes neither
the layout nor the VPN connection.

## Search and text tools

`file:` uses `fd` to search names under your home directory. Include `/` to
match paths. It skips hidden and ignored files and `node_modules`, ranking up
to 100 matches. File search and Base64 processing run locally.

`define:` and `tr:` send the query only when you press Enter or select the
submission row. Use two language codes followed by up to 500 UTF-8 bytes
for translation. Avoid sending confidential text to these public services.
Enter on a result copies the full text, including any part cut off in the preview.

## Clipboard history

Use `clip:` from Super+D or press **Super+Ctrl+C** directly. Type part of the
text, a file name, or a type such as `image`, `audio` or `file`. Select with
↑ / ↓, press Enter, then paste in the destination application. Escape leaves
the clipboard unchanged. The original Rofi and Fuzzel menus remain fallbacks.

**Ctrl+P** pins or unpins the selected entry. **Ctrl+Delete** removes it.
Pinned entries appear first. Copies are deduplicated and sorted by recency.
The list stays still while open; reopen to see new copies. Filtering uses
previews (up to 512 characters of text), filenames and media types.

**Desktop & bar → Clipboard history** controls capture, history size (1–500,
default 100) and payload storage (1–1024 MiB, default 128). Lowering limits
removes older unpinned entries. Pins count toward both limits but survive
cleanup. Clear history also removes pins after confirmation. Pausing keeps
saved entries available. Neither action clears the current system clipboard.

Both sessions use `$XDG_STATE_HOME/dotfiles/clipboard` (default
`~/.local/state/dotfiles/clipboard`). SQLite holds metadata and content-addressed
payloads; small PNG thumbnails live beside it. Storage limits include thumbnails
and exclude database overhead. History is private to the user and unencrypted.
The service skips recognized password-manager hints, but unmarked secrets can
still be saved. Legacy Greenclip and cliphist databases are left untouched.

Quickshell must be running to capture changes. X11 uses clipboard change
signals and `xclip`; Wayland uses `wl-paste --watch` and `wl-copy`. The Rofi
and Fuzzel fallbacks read the same history. Individual text or URI selections
are limited to 1 MiB, raster images to 32 MiB. Copy files in a file manager
offering `text/uri-list` or GNOME copied files. Audio, pictures, documents and
multi-file selections are restored as references to local originals, which
must still exist. Restoring a cut selection always copies it.

## Sharing

Type `share` or `share:` to send the current clipboard, a history item or
files selected in a dialog. On a clipboard entry, file or wallpaper, use
**Ctrl+O → Quick Share** to use the first destination with a one-hour link.
Both flows require confirmation. Only a successful HTTPS response replaces
the clipboard. The link can then appear in clipboard history.

On first use, or in **System Settings → Desktop & bar → Clipboard history →
Sharing destinations**, add an example, replace its target and save. The
editor writes a JSON array in `$XDG_CONFIG_HOME/dotfiles/sharing.json`
(default `~/.config/dotfiles/sharing.json`). Order matters. Quick Share
stops if the first destination cannot expire links. No default service
receives data. Run `scripts/backend build` from the Quickshell directory
after updating to install the `qs-share` helper.

- `s3`: use `s3://your-private-bucket/prefix` with a configured AWS CLI.
  For R2 use an AWS CLI profile with the account's S3 endpoint and region
  configured. Block public access and set a storage lifecycle rule.
  Presigned links expire; the objects remain until deleted.
- `rclone`: configure a remote with `rclone config`, then use `name:folder`.
  Requires `rclone link` support. Links can be permanent.
- `http`: an HTTPS endpoint accepting a multipart POST with field `file`
  and returning a single HTTPS URL as plain text. No expiry guarantee.
- `script`: absolute path to a trusted executable. It receives the staged
  file path and expiry in seconds (`0` when unspecified). Upload the file,
  create the public link and print only that HTTPS URL on success. Exit
  nonzero on failure. For example, a UniFi Drive adapter must create a
  public link through the installation's sharing API. Only set
  `"expiring": true` if the adapter enforces the requested lifetime and
  fails closed. The picker cannot verify a custom service's retention.
  Resolve credentials inside the adapter with e.g. `op run`; keep secrets
  out of settings, command arguments, URLs and logs.

Timed destinations offer 15 minutes, one hour or 24 hours. Files are
renamed, multiple files are zipped with generic names, and embedded metadata
is preserved. Select up to 256 regular files totaling 256 MiB. Symlinks and
folders are excluded. Cancellation or a failed link request can leave an
upload on the remote. Each provider command times out after five minutes.

## AI answers

Typing stays local. Choose how to submit either AI mode:

- **Enter** streams the answer here. Escape or editing the question while it
  runs sends the finished answer to a separate window. Use Ctrl+. to stop,
  Ctrl+Shift+C to copy or Page Up / Page Down to scroll.
- **Ctrl+Enter** closes the picker and opens the session in OpenCode in kitty.
  This keeps the session in OpenCode for follow-ups.
- **Shift+Enter** closes the picker and sends a desktop notification when done.
  Choose **View result** while the action is available (up to ten minutes).
  Dismissing the notification discards the result.

In `ai:` or `ask:`, use **↑ / ↓** to recall submitted questions. Type a prefix
to filter case-insensitively. Each question restores its original mode; Down
past the newest match restores the draft. Browsing never submits a question.
Leaving an in-progress answer this way sends it to a window when ready.

**Desktop & bar → AI question history** controls local SQLite storage. By
default the picker keeps the 100 most recent distinct questions in plain text,
using the latest mode for repeats. Lowering the limit trims older questions.
Disabling history pauses saving and recall. Clear history removes saved questions
from this picker, independently of sessions opened in the external tool.

The [OpenCode v2 adapter](../backend/src/opencode.rs)
([Python fallback](../scripts/picker-opencode.py)) uses the local service,
its configured model and sign-in, and the [picker agent](../../opencode/agents/picker.md).
Configure web search in OpenCode for `ask:`. It sends the question to the
search provider, then passes up to five excerpts to the model. Both modes deny
agent tools. Temporary sessions are deleted on completion or cancellation;
service failures or abrupt termination can leave a session behind. Provider
retention policies apply. Quickshell keeps answers in memory only.

To support another application, change the `backend` command in
`ApplicationPicker.qml`. `AiRequest.qml` starts a fresh adapter on submission,
writes one JSON line `{question, search, tool}` to stdin and reads one JSON
object per stdout line: `{delta: string}`, `{source: httpsUrl}`, `{error: string}`
or `{opened: true}` for a successful tool handoff. Exit after delivery. Handle
SIGTERM by cancelling upstream work. Keep authentication inside the adapter.

## Storage

- Keep portable preferences in the versioned [system settings](../../system-settings/README.md)
  schema. Use `StatePaths.local` with a fixed filename for small, machine-local
  Qt settings. This uses the platform state directory and keeps existing picker
  history in `$XDG_STATE_HOME/dotfiles/application-picker.conf` on Linux.
- `PickerAlarms.qml` uses Qt Quick Local Storage (SQLite, schema 1.0) in
  Quickshell's per-user application data directory. Deadlines are UTC epoch
  milliseconds. Scheduling, cancellation and expiry are transactional. The
  active list stays in memory. Do not sync this database across machines or
  use reminder labels for secrets.
- Only submitted AI questions enter question history. The first emoji search loads the installed
  GTK 4 English catalog into memory. Time-zone lookups use Python's `zoneinfo`.
  Web search sends the text to the browser only when you activate a result.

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
[`ApplicationPicker.qml`](../ApplicationPicker.qml). See [WebSearch.qml](WebSearch.qml)
for a synchronous example and [TimeZones.qml](TimeZones.qml) for a cancellable lookup.

- Use a lowercase keyword starting with a letter, followed by letters, digits
  or hyphens. The picker adds `:` and matches without regard to case. Optional
  `aliases` are single punctuation characters, like `["="]`. `:` is reserved.
  The first registration wins; a conflicting plugin is skipped in full.
- Plugins default to prefix-only. Set `globalSearch: true` to also receive
  ordinary input, optionally gated by a cheap `matchesGlobal: text => ...`
  predicate. Only opt in local, read-only queries safe for arbitrary typing.
  Global queries receive trimmed text and an empty prefix. Each plugin runs
  once per query regardless of aliases. Only its first three final results
  appear; previews, hints and errors stay in dedicated mode.
- Global ranking puts exact app names first, then `confidence: "high"` rows,
  app name prefixes, normal rows (default), remaining apps and finally
  `confidence: "low"` rows. Within each tier plugins appear in registration
  order. The registry reserves `provider` for routing. Set `confirm: true`
  on destructive rows to require confirmation in either mode.
- `query(text, respond, prefix, preview)` receives the text after the prefix with leading
  whitespace removed. Keep previews free of side effects. Return one response
  per query: `respond(rows)`, `respond([], "Hint")`, or
  `respond([], "Lookup failed", true)`. Use fresh rows with a string `name`,
  optional `detail`, a Lucide `symbol`, and any data needed for activation.
  Set `completion` to let Tab replace the text after the prefix.
- For asynchronous lookups, return a function that cancels the pending work.
  Call `preview(row)` synchronously to offer an immediate action while waiting.
  The picker shows a pending message, calls the cancellation function on input
  changes and dismissal, and ignores late replies. Bound external work with a
  timeout and debounce expensive lookups inside the plugin.
- `activate(row)` receives the selected row after the picker releases focus.
  Capture everything needed in the row since the field has already reset.
  An inline plugin sets `keepOpen` and receives `activate(row, delivery)`
  while the picker is visible. It handles closing the picker itself.
  Plugin results never count toward the frequent applications shelf.

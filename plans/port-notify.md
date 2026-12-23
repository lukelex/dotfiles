# Quickshell notification IPC

Picker alarms, clipboard failures and AI completions use `BackendService.postNotice`
alongside Bluetooth, Wi-Fi and KMonad. A disabled or unready backend, unavailable
channel or oversized frame leaves delivery to the original command. Once written,
requests are never replayed. Fire-and-forget notices can be lost if the worker or
notification owner fails after dispatch. Deploy QML and the rebuilt backend together.
Standalone scripts and compatibility implementations retain their own delivery paths.

AI requests send only the result kind and routing ID with empty text fields.
Rust supplies the fixed summary and View result action. Server expiry stays at
the default (-1); the action wait ends after 600 seconds. Closing or timing out
discards the job. Destruction cancels routing without closing a possibly reused
native ID. As with command failure, delivery errors or channel interruption show
the local result window. Clipboard capture/configuration failures stay silent.

## Isolated check

From `linux/config/quickshell/backend` with Rust 1.81:

```sh
CARGO_BUILD_JOBS=1 cargo build --release --locked --bin qs-backend --example notices
CARGO_BUILD_JOBS=1 cargo test --release --locked --bin qs-backend notices::
PYTHONPATH=. DISPLAY= WAYLAND_DISPLAY= dbus-run-session -- python3 -B tests/server.py "$PWD/target/release/qs-backend"
timeout 15 target/release/examples/notices target/release/qs-backend legacy
timeout 15 target/release/examples/notices target/release/qs-backend
```

The example starts a private bus and mock owner. One run of 100 reminders via
`timeout` and `notify-send` used 743.5 ms child CPU and 8,888 KiB peak child RSS.
One fresh backend handling 100 reminders plus one clipboard and four AI notices
used 24.4 ms and 17,996 KiB. The latter also checks reordered responses, close,
payload privacy and a late action after cancellation. `getrusage` excludes the
mock and running daemon. Peak RSS covers the whole largest child, including the
shared backend's startup cost; incremental resident memory was not measured.
No live desktop, rendering, or ten-minute wall-clock expiry test was run.

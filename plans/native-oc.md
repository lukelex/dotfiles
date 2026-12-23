# OpenCode picker adapter

Build the release binaries before selecting `QS_BACKEND=rust`. Each submission
starts `qs-opencode`, a thin entry point for `qs_backend::opencode`. Selecting
`QS_BACKEND=python` restores the unchanged Python adapter. `AiRequest.qml` still
owns the job, sends one line on stdin, batches deltas and handles cancellation.

The helper reads the v2 registration privately, connects directly to literal
HTTP loopback addresses, disables proxies and redirects, and emits only picker
events and public errors. It subscribes before prompting and filters the shared
stream by session. The picker agent has an explicit deny-all rule. Only a
successful terminal handoff retains its session.

SIGTERM or the 100-second alarm wakes stdin and service startup waits. Curl
checks cancellation on progress callbacks, which can take about a second on
an idle connection. Failed jobs attempt interrupt (one second) and deletion
(two seconds) even after cancellation. Forced exit, service failure or losing
the session creation response can leave a session behind.

## Isolated release measurement

From `linux/config/quickshell/backend`, Rust 1.81:

```sh
CARGO_BUILD_JOBS=2 cargo build --locked --release --bin qs-opencode
CARGO_BUILD_JOBS=2 cargo test --locked --release --test opencode -- --include-ignored --nocapture --test-threads=1
```

Median of seven fresh processes per implementation on this host. Linux
`wait4` measured user plus system CPU and peak RSS for the adapter alone.
The fixture uses a private home, mock registration and loopback HTTP server,
one usable search excerpt, fragmented SSE with an unrelated session, one
answer delta and deletion. It excludes Quickshell, timeout, the mock server,
service startup and model execution.

| Adapter | CPU | Peak RSS |
| --- | ---: | ---: |
| Python | 57.111 ms | 19,440 KiB |
| Rust | 6.202 ms | 10,164 KiB |

The tests also cover disconnects, SIGTERM, redirects, endpoint rejection and
handoff with a stub terminal. No live service, provider, terminal, desktop
session or real registration was used. Live startup and UI behavior remain
unverified.

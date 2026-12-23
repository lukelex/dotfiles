# Quickshell user unit operations

After the existing socket checks, `--session-start` probes for a compatible
Rust binary. It subscribes to the user manager before replacing the session
environment and restarting quickshell.service. The allowlists match the CLI
paths. Rebuild uses TryRestartUnit; switching to Rust reloads first. Switching
to Python retains systemctl so rollback works with a broken or absent binary.

The launcher keeps the CLI for old binaries and Python selection. Exit 77
means invalid UTF-8 or unavailable manager/subscription before any mutation.
Once environment replacement, reload or a job has been attempted, any error
is final. Method replies have the shared two-second bound. Job completion
requires the matching owner's JobRemoved within 120 seconds. A canceled job
fails. A timeout or interrupted waiter can leave work running; inspect state
before manual recovery. Existing socket-driven cancellation, power/inhibitor
handling, privileged commands and legacy helpers are unchanged.

## Private validation

Rust 1.81, CARGO_BUILD_JOBS=1, locked release build of qs-backend and
`cargo test --locked --release --lib systemd::` in the backend directory.
Private tests cover environment filtering, reload ordering, job identity,
early signals, failure, timeout and fallback. A private bus without a manager
returned 77. Startup Node tests (25), Docker ShellCheck, targeted rustfmt and
whitespace checks passed. No live desktop, systemd or authorization tests.

Run `cargo test --locked --release --lib systemd::tests::private_jobs -- --nocapture`
with QS_JOB_BENCH set to each mode. One run of 100 simulated try-restarts:

| Mode | Process CPU ms | Child CPU ms | Process peak KiB | Child peak KiB |
| --- | ---: | ---: | ---: | ---: |
| cli | 43.06 | 282.82 | 14712 | 14712 |
| native | 92.05 | 0 | 14568 | 0 |

getrusage includes the test process and mock manager, excludes the private bus
daemon and reports independent peak values. The CLI stub logs arguments.
This compares transport costs only; it omits launcher and Rust binary startup.
No recurring work was added.

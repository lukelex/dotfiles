# Quickshell timedated port

Date & Time keeps its existing `ListTimezones` and `GetAll` reads, validation
and refreshed snapshot. The suggestion flow keeps its local safety checks,
explicit lookup, comparison with the captured zone and readback after apply.
Neither flow changes locale handling, systemd unit management or subscriptions.

`qs_backend::timedated` reads `Timezone` through `Properties.Get` on a private
system connection. This also activates an idle timedated before a write.
If the read fails, the existing bounded `timedatectl` command is available.
After dispatch, denial, malformed reply, disconnect, cancellation and timeout
all end the attempt. Both setters pass `interactive=true` for polkit.

The reply queue belongs to one request. A closed control socket prevents
dispatch and interrupts a pending reply within a 50 ms wait interval. Dropping
the connection cannot undo a change already accepted by timedated. Connection
setup itself uses libdbus's synchronous system bus handshake. The probe has
a two-second reply limit; setters retain 45 seconds for suggestions and 50
seconds for desktop actions.

## Isolated checks

From `linux/config/quickshell/backend`, use Rust 1.81 and `CARGO_BUILD_JOBS=1`:

```sh
cargo build --release --locked --offline --bin qs-backend --bin qs-desktop
cargo test --release --locked --offline --test timedated
cargo test --release --locked --offline --bin qs-backend timezone::
PYTHONPATH=$PWD QS_TEST_DESKTOP=$PWD/target/release/qs-desktop dbus-run-session -- python3 -B tests/pages.py
cargo fmt --all -- --check
```

The integration test uses its own dbus-daemon and a mock service. No live
timezone, NTP, network, graphical prompt or desktop session was exercised.

## CPU and memory

Median of 31 fresh release `qs-backend timezone apply Europe/Oslo UTC`
processes per build. A temporary Rust harness collected `wait4` user + system
CPU and peak RSS, verifying `applied` on every run. Both builds used private
D-Bus, fixture-only PATH, Ethernet and location stubs. The cached baseline
used a shell timedatectl stub; the new binary had only the timedated mock.

| Build | CPU per apply | Peak RSS |
| --- | ---: | ---: |
| Before | 19.268 ms | 17,180 KiB |
| Native | 18.345 ms | 17,420 KiB |

CPU fell 4.8% and peak RSS rose 240 KiB in this sample. Measurements include
process startup and waited helpers, exclude the mock server and bus, and
do not estimate real authentication cost. No recurring work was added.

# Manual USB mount and unmount

The Rust backend shares the automounter's four-second GetManagedObjects
lookup. It matches the exact NUL-terminated Block.Device on one filesystem
object, then checks USB membership and the supplied disk generation against
fresh inventory. The server still requires a generation. Standalone commands
still accept a path alone. UDisks has no atomic generation check, so physical
replacement after validation remains possible.

Mount and Unmount go to the unique owner that answered discovery, with a
45-second reply timeout and empty options for normal polkit interaction.
The desktop must supply any required authentication agent. Background mounts
still suppress prompts. There is no force, unlock or fstab policy change.
Only failure to connect or read the object inventory permits udisksctl
fallback. Missing or ambiguous targets fail closed. A dispatched call can
complete after a timeout or disconnect; the backend never retries it.

## Private fixture

From `linux/config/quickshell/backend`, save the baseline release binary
as `target/usb-before` before building the change. Use Rust 1.81 and
`CARGO_BUILD_JOBS=1`.

```
cargo build --release --offline --locked --bin qs-backend
cargo test --release --offline --locked --test automount
QS_TEST_RUST_BACKEND=$PWD/target/release/qs-backend node --test ../tests/usb-storage.test.cjs
QS_MEASURE_USB=$PWD/target/usb-before cargo test --release --offline --locked --test automount -- --nocapture
QS_MEASURE_USB=$PWD/target/release/qs-backend cargo test --release --offline --locked --test automount -- --nocapture
```

Each measurement launches 50 standalone mounts with a stub lsblk. Linux
getrusage reports total child CPU and maximum child RSS, excluding the
running private bus and mock server. The baseline runs a shell stub that
records arguments, so the comparison omits real udisksctl work. No hardware,
live service, desktop session or polkit prompt is exercised.

| Release binary | Total CPU | Peak RSS | Native Mount calls |
| --- | ---: | ---: | ---: |
| ab4d1924 with CLI stub | 827.1 ms | 17,440 KiB | 0 |
| Native | 794.7 ms | 17,872 KiB | 50 |

These are single runs dominated by process startup. The fixture also checks
the unique destination, manual versus background authorization options,
stale generations, missing paths and denial without command replay.

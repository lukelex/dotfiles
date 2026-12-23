# Native picker providers

Build `qs-lookup` in `linux/config/quickshell/backend` with
`CARGO_BUILD_JOBS=2 cargo build --locked --release --bin qs-lookup`.
`QS_BACKEND=rust` selects the new modes. Unset it to use the existing Python
helpers. A failed request never retries through the other backend.

`define` and `tr` read one JSON string on stdin. Only the chosen provider
receives the encoded lookup. `fx` reads no input and requests the same EUR
table for all conversions. Currency.qml still owns the one-hour cache.
PickerLookup.qml retains its debounce, cancellation and stale reply handling.

The shared libcurl request uses fixed HTTPS origins, system trust and default
hostname verification. Redirects are disabled to keep queries on the chosen
origin. The word providers have a 512 KiB cap and five-second total deadline;
rates have 64 KiB and three seconds. The outer deadlines remain seven and four
seconds. Oversized bodies are rejected. Invalid rates produce JSON null,
which reaches the same unavailable state as an empty Python response.

## Local validation

Rust 1.81, two build jobs. `cargo test --locked --release --lib picker::`
covers synthetic responses, encoding, HTML references, quotas, rate filtering,
HTTP errors and overflow. A stalled loopback CONNECT proxy verified that
SIGTERM closed all three connections without output and that synthetic query
text stayed out of argv and CONNECT headers. No live provider, successful TLS
handshake or desktop session was exercised.

Mean per invocation over 20 fresh processes per mode and implementation,
using Linux `wait4` user + system CPU and peak RSS. Both implementations used
`https_proxy` pointing at a bound, non-listening loopback port in a cleared
environment. Input was `en pt test` for word queries. These numbers cover
startup and connection refusal; successful response processing is excluded.

| Mode | Python CPU ms | Rust CPU ms | Python peak KiB | Rust peak KiB |
| --- | ---: | ---: | ---: | ---: |
| define | 118.46 | 7.19 | 25730 | 11797 |
| tr | 101.58 | 6.98 | 25773 | 11776 |
| fx | 127.91 | 7.21 | 26694 | 11768 |

# Wallpaper image memory

`qs-wallpaper` and `qs-backend wallpaper` run JPEG and ordinary 8-bit PNG
thumbnail and frame crop work in a short-lived Rust worker. It uses GdkPixbuf
(already in GTK's dependency tree; tested with 2.44.8 and Rust 1.81). Both
entrypoints use `/proc/self/exe` so the resident process can release decoder
memory and use the existing process-group timeout. Thumbnail generation and
fallback share five seconds. Crop workers have a 15-second timeout.

The worker reads from one file descriptor, requests scaled JPEG thumbnails,
applies embedded orientation before cropping, shares the crop rectangle with
the command fallback and uses a subpixbuf view. The parent retains ownership
of cache publication, staging, rollback and display commands.

## Measurements

Medians of three isolated release CLI runs per cell on this Arch machine,
comparing the existing release helper with the modified helper. RSS is in
KiB, CPU is user + system seconds, elapsed is seconds. Each pair is old → new.

| 3840×2160 input and operation | Peak RSS | CPU | Elapsed |
| --- | ---: | ---: | ---: |
| JPEG thumbnail | 132740 → 37584 | 0.11 → 0.08 | 0.12 → 0.19 |
| PNG thumbnail | 132276 → 38104 | 0.16 → 0.04 | 0.16 → 0.14 |
| JPEG crop | 211148 → 61880 | 0.62 → 0.13 | 0.47 → 0.26 |
| PNG crop | 210548 → 61720 | 0.67 → 0.10 | 0.52 → 0.20 |

Generated with `magick -size 3840x2160 gradient:red-blue -depth 8 -write input.jpg PNG24:input.png`.
Used zsh `TIMEFMT="%M KiB %U %S %E"` and `time` on each invocation below,
with an isolated HOME, preferences containing an empty wallpaper folder,
private XDG data/runtime directories, fresh XDG cache per trial, no display
connection and `xwallpaper` stubbed with `/usr/bin/true`.

```sh
qs-wallpaper thumbnails "" "$input"
qs-wallpaper choose "$input" --position fill --frame '{"mode":"crop","width":1920,"height":1080,"zoom":1,"x":0.5,"y":0.5}'
```

The 320×200 thumbnail box produces 320×180 for this aspect ratio. Crop
output was 1920×1080 PNG. `%M` measures the largest individual peak reported
by wait accounting; concurrent parent, decoder and sandbox RSS are not
summed. JPEG thumbnail elapsed time increased despite lower CPU and RSS.
These synthetic gradients do not characterize every photo or decoder.

## Scope and checks

The fast path caps each raster at 12 MP and 16384 per axis, and input files
at 64 MiB. These are eligibility checks, not a hard RSS bound. Larger images,
16-bit or EXIF/ICC/animated PNG, exposed ICC profiles, other formats and
decoder failures use ImageMagick. Blur and color padding, legacy gravity
cropping and panorama slicing retain their existing commands. Bilinear
resampling and encoder settings can change fine detail and compressed bytes.

Validation: release Rust wallpaper tests cover crop bounds, colors, EXIF
rotation, thumbnail sizing and fallback. `wallpaper-power.test.cjs` exercises
cache reuse, invalidation, framing, rollback and mocked X11/Wayland layouts
with `QS_TEST_WALLPAPER` pointing at the release helper. No live desktop test.

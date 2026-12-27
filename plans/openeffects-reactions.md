# OpenEffects: richer gestures and performant animations

Status: proposed implementation plan; not implemented.

## Goal and approach

Extend OpenEffects in a separate development fork, with upstream contributions
as the preferred long-term outcome. Keep this dotfiles repository responsible
for installation, configuration, and service lifecycle only.

Deliver richer gesture-triggered reactions through the existing virtual camera
under i3/X11 and Hyprland/Wayland. Preserve local processing, manual CLI/D-Bus
triggers, bypass, and release of the physical camera when no consumer remains.

The current baseline is OpenEffects 0.1.4. We verified video delivery and gesture
reactions on X11, with Edge's WebRtcPipeWireCamera feature explicitly enabled.
Chrome is the shared browser configuration. This is evidence for the tested
setup, not a claim of comprehensive upstream X11 support.

## 1. Establish a diagnosable baseline

- Pin the upstream revision, models, and build dependencies.
- Add rate-limited error reporting for palm and landmark inference; the current
  pipeline silently discards some inference errors.
- Expose candidate gesture, confidence, confirmation progress, and cooldown in
  an optional diagnostic preview with hand landmarks.
- Distinguish model availability from successful model loading and inference.
- Measure baseline capture FPS, processing latency, CPU use, memory, and idle
  behavior on the target laptop. Record enabled effects and camera resolution.
- Investigate the observed restart-sensitive gesture behavior with repeatable
  start/stop tests; do not assume the successful restart identified its cause.

Acceptance: failures can be localized to detection, classification, triggering,
rendering, or output without relying on visual guesswork.

## 2. Separate gestures, triggers, and visual effects

Proposed flow:

```text
Capture frames ────────────────────────────────→ compositor → virtual camera
      │                                               ↑
      └→ latest-frame inference → landmarks → gestures → effect events
CLI / D-Bus manual triggers ───────────────────────────┘
```

- Recognizers produce timestamped candidates, not rendering commands.
- A trigger state machine handles confirmation, gesture priority, release, and
  cooldown, then emits an effect event.
- Effect events carry an effect ID, start time, seed, duration, intensity,
  normalized anchor positions, and optional tracked-hand identity.
- Rendering accepts manual and gesture events through the same interface.
- Define bounded active-effect and particle counts plus interruption rules.
- Keep existing reaction IDs compatible or provide explicit configuration
  migration. Make gesture-to-effect mappings configurable.
- Use presentation timestamps or monotonic elapsed time, not frame counters.
  Clamp simulation steps after stalls; do not replay seconds of missed physics.

Acceptance: each effect can be tested deterministically without a physical hand.

## 3. First gesture/effect set

| Gesture | Proposed animation |
| --- | --- |
| One peace sign | Balloons rising through the scene |
| Two peace signs | Confetti burst |
| Two thumbs up | Fireworks |
| Two thumbs down | Rain with a subtle darkened scene |
| Two-hand heart | Glowing heart outline and light trails |
| Two horns signs | Sweeping laser beams |

Preserve existing emoji effects as selectable alternatives. Ship peace signs,
balloons, and confetti first. Add the rest after trigger behavior is stable.

Recognition improvements:

- Finger-joint angles and palm-relative geometry for rotation tolerance.
- Stable hand identities and explicit handling of missing or occluded hands.
- Two-hand poses take priority over matching single-hand poses; allow a short
  arbitration interval so the first detected hand does not trigger prematurely.
- Confidence thresholds, configurable hold times, and hysteresis.
- Release-before-retrigger, per-effect cooldowns, and per-gesture enablement.
- Clear held candidates after tracking loss; expire stale inference results.
- Later: actual waves, claps, and drawn shapes using timestamped motion history.
  An open palm alone should not be described as motion-based wave detection.

Acceptance: ordinary conversation rarely triggers effects; a deliberate held
pose triggers once, consistently across supported frame rates.

## 4. High-level architecture for fancier animations

### 4.1 Start with 2.5D, not a full 3D engine

Most desired effects can be convincing with animated textured quads, depth
ordering, procedural geometry, and selective lighting:

- Balloons: sprite atlas or lightweight mesh, gentle oscillation, depth-scaled
  size, and plausible motion rather than expensive physical simulation.
- Confetti: instanced quads with rotation, gravity, drag, and varied depth.
- Fireworks: seeded burst particles and additive trails, with optional bloom.
- Rain: batched streaks plus a restrained full-frame color adjustment.
- Lasers: procedural beam geometry or shaders with controlled additive blending.
- Hearts: signed-distance-field outlines or tessellated curves with glow/trails.

Use licensed original/open assets, preprocessed into atlases. Decode and upload
assets once; do not load PNGs or allocate per-particle resources every frame.
Full 3D geometry is a later option for effects that demonstrably benefit from it.

### 4.2 Prefer a GStreamer-native GPU compositor

First prototype a custom GStreamer GL filter/compositor because OpenEffects
already uses GStreamer. Evaluate offscreen OpenGL/EGL on the target Intel GPU
under both display servers. Being offscreen does not automatically make context
creation or device selection portable; verify both sessions explicitly.

Suggested pipeline:

```text
Camera decode → upload / GPU-compatible buffers → camera/effect compositor
                                                 ├ background particles
                                                 ├ person-mask composition
                                                 ├ foreground particles
                                                 └ optional post-processing
             → output color conversion → PipeWire video source
```

Run this beside the existing CPU path during development, selected by renderer
capability and configuration. Retain the current output format initially to
isolate rendering work from camera-compatibility changes.

Prototype wgpu/Vulkan only if the GL path cannot meet compatibility or performance
needs. It offers a useful renderer API, but GPU-context sharing, DMA-BUF import,
synchronization, and integration with GStreamer are additional engineering work.
Do not introduce two production GPU backends before the first is validated.

### 4.3 Be explicit about buffer transfers

The inspected baseline converts and processes CPU buffers and bridges them into
the PipeWire provider. Adding a GPU renderer alone will not make it zero-copy.

Stage the work:

1. Measure the current buffer copies and color conversions.
2. Prototype one upload and one readback per frame, with GPU effects batched
   between them. Benchmark the complete path, not just shader execution.
3. Reuse staging buffers and pipeline transfers where supported, while bounding
   frames in flight to avoid trading throughput for noticeable call latency.
4. If transfers dominate, investigate a native PipeWire/SPA DMA-BUF output and
   compatible GPU-memory negotiation across the pipeline.

DMA-BUF support must be negotiated with consumers, including formats, modifiers,
ownership, lifetime, and synchronization. Keep shared-memory output as a fallback
for browsers or drivers that cannot consume the GPU buffers. Never advertise
zero-copy until measurements and negotiated buffers demonstrate it.

### 4.4 Keep inference off the rendering critical path

- Run hand inference on a worker using a bounded, latest-frame-only input slot.
- Start around 10–15 inference updates/second while rendering at camera cadence;
  adjust from measurements rather than requiring inference on every frame.
- Attach timestamps and coordinate transforms to all results. Smooth anchors
  and interpolate only within a bounded freshness window.
- Prefer a downscaled capture branch for CPU inference so a GPU renderer does
  not need a full-resolution readback just to detect hands.
- If capture becomes GPU-native, compare small asynchronous readbacks against
  GPU inference before choosing; neither is automatically faster on an iGPU.
- Keep gesture detection in original-camera coordinates, then transform anchors
  through center-stage crop, scale, and mirroring into output coordinates.
- When inference falls behind, drop old work. Do not queue frames or block video.

### 4.5 Add depth-aware layering without pretending to have full scene depth

Reuse person segmentation to split background and foreground effects:

1. Render background effects over the camera/background treatment.
2. Composite the person using the segmentation mask.
3. Render foreground particles and hand-anchored details.

A binary/soft person mask gives occlusion, not metric depth. Treat per-particle
depth as an artistic approximation unless a separate depth model is justified.

- Compute masks at reduced resolution and upscale with edge-aware filtering.
- Stabilize temporally, but expire masks after tracking loss rather than leaving
  a persistent cutout. Account for crop/mirror changes.
- Improve the known extended-hand segmentation failure before promising precise
  hand occlusion. Evaluate landmark-derived hand coverage as an additional prior.
- Fall back to foreground-only effects if segmentation is unavailable or stale.
- Avoid mandatory blur/segmentation inference for effects that do not use it.

### 4.6 Bound rendering cost

- Batch particles by atlas, material, and blend mode; use instancing.
- Preallocate particle pools and reuse framebuffers and upload buffers.
- Minimize full-screen passes and transparent overdraw, especially on an iGPU.
- Perform bloom/glow at reduced resolution, then composite once.
- Limit particles, trails, emitters, and concurrent effects by a quality tier.
- Keep camera output resolution and cadence stable; reduce effect quality first.
- Use a rolling frame-time budget with hysteresis to avoid rapid quality toggles.
- Release or park GPU/inference work when the final camera consumer disconnects.
  Cache assets within a measured memory budget; no idle animation/render loop.
- On renderer failure, provide a clearly reported CPU fallback or camera
  passthrough, with bounded recovery rather than endless retry loops.

## 5. Performance goals and decision gates

Initial targets, to validate rather than claim as achieved:

- Sustain 1280×720 at 30 fps on the current integrated-GPU laptop.
- Aim for compositor work below 5 ms/frame for typical effects; measure p50/p95.
- Aim for no more than one additional frame of pipeline latency over baseline.
- Keep queues bounded to one pending frame where practical.
- Return to near-baseline idle CPU/GPU usage and release the webcam when unused.
- Evaluate 1080p/30 only after 720p is stable; document hardware and quality tier.

Measure separately: decode, upload, inference, segmentation, rendering, readback,
color conversion, publishing, browser capture, and end-to-end call latency.
Use asynchronous GPU timers where available; synchronous timing can itself stall
the pipeline. Include long runs, thermal throttling, and simultaneous call load.

Decision gates:

- Keep CPU rendering for simple effects if it meets the budget.
- Adopt the GL compositor only if the end-to-end result improves or enables
  effects that the CPU path cannot sustain.
- Pursue DMA-BUF only if transfer costs justify its complexity.
- Add full 3D/depth inference only for a specific effect with a measurable benefit.

## 6. Validation

- Synthetic landmark fixtures for gesture geometry, priority, timing, tracking
  loss, cooldown, and release-before-retrigger.
- Consented recorded clips spanning lighting, skin tones, orientation, partial
  occlusion, and normal conversational movement. Keep personal footage out of
  the repository; use distributable fixtures for CI.
- Deterministic seeds and timestamps for effect snapshots and lifecycle tests.
- Test 15/30/60 fps, dropped frames, resolution changes, and long pauses.
- Real calls and preview windows in Chrome and Edge under X11 and Wayland.
- CPU-only, GPU-enabled, and GPU-failure paths; check fallback output quality.
- Multiple consumers, camera switching, suspend/resume, daemon restart, and
  rapid connect/disconnect. Confirm last-consumer shutdown releases resources.
- Measure false-positive rate, deliberate-trigger success, and trigger latency
  separately from video latency. Set thresholds after collecting a baseline.

## 7. Delivery milestones

1. Diagnostics, baseline benchmarks, and reliable trigger state machine.
2. Effect interface plus peace-sign balloons and double-peace confetti on CPU.
3. Offscreen GL prototype with a demanding fireworks scene; compare total cost.
4. Production renderer selection, particle batching, bounded quality tiers, and
   CPU fallback. Add rain, hearts, and lasers.
5. Segmentation-aware layering and hand-mask improvements.
6. Motion gestures, additional effects, and focused upstream pull requests.
7. Publish a pinned native build, then update the dotfiles installer version and
   checksums. Validate installation, upgrade, and rollback on a clean system.

Keep the existing release as the default until the fork passes the camera and
idle-resource tests. Do not make dotfiles sync compile a development branch.

## References inspected during planning

- https://github.com/funinkina/openeffects/tree/v0.1.4
- `daemon/src/inference/hand.rs` and `gesture.rs`: current landmark/pose pipeline.
- `daemon/src/pipeline/filters/oe_effects.rs`: inference cadence and triggers.
- `daemon/src/pipeline/filters/reactions.rs`: CPU emoji particle compositor.
- `daemon/src/pipeline/builder.rs`, `bridge.rs`, and `provider.rs`: capture,
  processed-frame transfer, and native PipeWire source lifecycle.

Recheck these interfaces against the chosen fork revision before implementation.

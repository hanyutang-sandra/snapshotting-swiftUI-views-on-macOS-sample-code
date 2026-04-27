# SnapshotPerf

## What this is

A minimal macOS SwiftUI app that demonstrates and benchmarks the SwiftUI view-snapshotting techniques covered in the companion blog post: [Snapshotting SwiftUI Views on macOS (Three Approaches and an ImageRenderer Gotcha)](https://blog.hanyutang-sandra.site/tech/2026/04/26/snapshotting-swiftUI-views-on-macOS/). The UI groups approaches the same way the post does, and the benchmark times every variant in a single run.

## The problem it illustrates

A shared SwiftUI view whose state mutates synchronously, with snapshot capture racing the mutation. The async path captures the wrong state; the synchronous live-view path captures the right one. Use the "Race condition" section in the running app to see this directly.

## Approaches demonstrated

### 1. Live view approaches
Source: an on-screen `NSHostingView`.

- `cacheDisplay(in:to:)` — sync; copies pixels from the already-laid-out view.
- `CALayer.render(in:)` — sync variation; same primitive, lower-level wrapping.
- Bg-queue async — production-shape pipeline that runs bitmap allocation and resize off main while keeping the actual drawing on main. Trades a race window for the perf savings.

### 2. ImageRenderer (macOS 13+)
Source: a fresh SwiftUI view value. SwiftUI-native, no window required. Beware the `GeometryReader` + `ScrollView` blank-output gotcha covered in the blog.

### 3. Off-screen NSWindow approaches
Source: a fresh SwiftUI view value, laid out inside a hidden window.

- Per-call alloc — allocate a new `NSWindow` every snapshot.
- Reused window — keep one off-screen `NSWindow` around and swap its `contentView` per snapshot. Skips the per-call window allocation, which is the heaviest line in this pipeline.

## Running the app

- `swift run` from the project root, or
- `open Package.swift` in Xcode and run the `SnapshotPerf` scheme.

## Profiling in Instruments

- Open the scheme in Xcode, then Product → Profile.
- Pick the Time Profiler or Points of Interest template.
- The approaches emit `os_signpost` spans under subsystem `dev.snapshotperf`, category `snapshot`:
  - `LiveCacheDisplay`, `LiveLayerRender`, `LiveAsync`
  - `ImageRenderer`
  - `OffscreenWindow`, `OffscreenWindowReused`
- Filter the timeline by these names to compare per-approach cost.

## Project layout

- `Sources/SnapshotPerf/SnapshotPerfApp.swift` — App entry point and window setup.
- `Sources/SnapshotPerf/SampleView.swift` — `SampleModel` (shared `ObservableObject`) and `SampleView` (the view being snapshotted).
- `Sources/SnapshotPerf/Snapshotters.swift` — All snapshot functions plus `ReusedOffscreenWindowSnapshotter`. Each is wrapped in an `os_signpost` span.
- `Sources/SnapshotPerf/ContentView.swift` — Showcase UI: live view, snapshot buttons grouped by approach, race-condition demo, and benchmark.

## Notes

- macOS 13+ deployment target so `ImageRenderer` does not need an availability gate inside the demo code.
- The off-screen window snapshotter calls `window.close()` in a `defer` — required to avoid leaking the window into `NSApp.windows`.
- The benchmark uses an `async` runloop; the bg-queue async variant is awaited per iteration via `withCheckedContinuation` so the runloop stays free for its main-thread hops. The sync approaches still block main between iterations.
- The `CALayer.render(in:)` variant uses a 1x bitmap. The output is softer on Retina than the `cacheDisplay` variant, which inherits the view's backing scale automatically.

import AppKit
import SwiftUI

@MainActor
final class LiveSampleHost: ObservableObject {
    let model = SampleModel()
    let hostingView: NSHostingView<AnyView>
    let reusedWindowSnapshotter: ReusedOffscreenWindowSnapshotter

    init() {
        let model = self.model
        let host = NSHostingView(rootView: AnyView(SampleView().environmentObject(model)))
        host.frame = NSRect(x: 0, y: 0, width: 420, height: 280)
        self.hostingView = host
        self.reusedWindowSnapshotter = ReusedOffscreenWindowSnapshotter(size: NSSize(width: 420, height: 280))
    }
}

struct LiveSampleHostView: NSViewRepresentable {
    let host: LiveSampleHost
    func makeNSView(context: Context) -> NSView { host.hostingView }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var host = LiveSampleHost()

    @State private var liveCacheImage: NSImage?
    @State private var liveLayerImage: NSImage?
    @State private var liveAsyncImage: NSImage?
    @State private var rendererImage: NSImage?
    @State private var offscreenImage: NSImage?
    @State private var offscreenReusedImage: NSImage?

    @State private var raceImage: NSImage?
    @State private var raceLabel: String = ""

    @State private var benchmarkLog: String = ""
    @State private var benchmarkRunning = false

    private let snapshotSize = NSSize(width: 420, height: 280)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                liveSection
                Divider()
                snapshotSection
                Divider()
                raceSection
                Divider()
                benchmarkSection
            }
            .padding(20)
        }
    }

    // MARK: - Section 1: Live view + item switcher

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Live view")
                .font(.title2).bold()
            HStack(alignment: .top, spacing: 16) {
                LiveSampleHostView(host: host)
                    .frame(width: 420, height: 280)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Switch item:").font(.headline)
                    Picker("", selection: Binding(
                        get: { host.model.current },
                        set: { newValue in
                            DispatchQueue.main.async { host.model.switchTo(newValue) }
                        }
                    )) {
                        ForEach(SampleModel.Item.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text("Mutating the model updates the on-screen view immediately.")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - Section 2: Snapshot approaches (mirrors blog taxonomy)

    private var snapshotSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Snapshot approaches")
                .font(.title2).bold()

            VStack(alignment: .leading, spacing: 12) {
                Text("1. Live view approaches").font(.headline)
                Text("Source: the on-screen NSHostingView above.")
                    .font(.caption).foregroundColor(.secondary)
                HStack(alignment: .top, spacing: 16) {
                    snapshotColumn(
                        title: "cacheDisplay",
                        image: liveCacheImage,
                        action: {
                            liveCacheImage = snapshotLiveViewCacheDisplay(host.hostingView)
                        }
                    )
                    snapshotColumn(
                        title: "CALayer.render(in:)",
                        image: liveLayerImage,
                        action: {
                            liveLayerImage = snapshotLiveViewLayerRender(host.hostingView)
                        }
                    )
                    snapshotColumn(
                        title: "Async (bg queue)",
                        image: liveAsyncImage,
                        action: {
                            snapshotLiveViewAsync(
                                view: { [weak host] in host?.hostingView },
                                targetSize: snapshotSize
                            ) { image in
                                liveAsyncImage = image
                            }
                        }
                    )
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("2. ImageRenderer").font(.headline)
                Text("Source: a fresh SwiftUI view value.")
                    .font(.caption).foregroundColor(.secondary)
                HStack(alignment: .top, spacing: 16) {
                    snapshotColumn(
                        title: "ImageRenderer",
                        image: rendererImage,
                        action: {
                            rendererImage = snapshotViaImageRenderer(
                                SampleView().environmentObject(host.model),
                                size: snapshotSize
                            )
                        }
                    )
                    Spacer().frame(maxWidth: .infinity)
                    Spacer().frame(maxWidth: .infinity)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("3. Off-screen NSWindow approaches").font(.headline)
                Text("Source: a fresh SwiftUI view value, laid out in a hidden window.")
                    .font(.caption).foregroundColor(.secondary)
                HStack(alignment: .top, spacing: 16) {
                    snapshotColumn(
                        title: "Per-call alloc",
                        image: offscreenImage,
                        action: {
                            offscreenImage = snapshotViaOffscreenWindow(
                                SampleView().environmentObject(host.model),
                                size: snapshotSize
                            )
                        }
                    )
                    snapshotColumn(
                        title: "Reused window",
                        image: offscreenReusedImage,
                        action: {
                            offscreenReusedImage = host.reusedWindowSnapshotter.snapshot(
                                SampleView().environmentObject(host.model),
                                size: snapshotSize
                            )
                        }
                    )
                    Spacer().frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func snapshotColumn(title: String, image: NSImage?, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Button("Snapshot", action: action)
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 200, height: 133)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4]))
                        .frame(width: 200, height: 133)
                        .overlay(Text("no snapshot").font(.caption).foregroundColor(.secondary))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Section 3: Race condition demo

    private var raceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Race condition demo")
                .font(.title2).bold()
            Text("Each button captures, then immediately mutates the shared model. Async paths capture the wrong (post-mutation) state; sync live-view capture commits before the mutation.")
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("Async snapshot, then mutate") {
                    runAsyncRace()
                }
                Button("Sync live-view snapshot, then mutate") {
                    runSyncRace()
                }
            }
            HStack(alignment: .top, spacing: 16) {
                Group {
                    if let raceImage {
                        Image(nsImage: raceImage)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 300, height: 200)
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [4]))
                            .frame(width: 300, height: 200)
                            .overlay(Text("no capture yet").font(.caption).foregroundColor(.secondary))
                    }
                }
                if !raceLabel.isEmpty {
                    Text(raceLabel)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func nextItem(after item: SampleModel.Item) -> SampleModel.Item {
        let all = SampleModel.Item.allCases
        let idx = all.firstIndex(of: item) ?? 0
        return all[(idx + 1) % all.count]
    }

    private func runAsyncRace() {
        let captured = host.model.current
        let next = nextItem(after: captured)
        snapshotLiveViewAsync(
            view: { [weak host] in host?.hostingView },
            targetSize: snapshotSize
        ) { [self] image in
            self.raceImage = image
            self.raceLabel = "Captured intent: \(captured.rawValue)\nModel is now: \(host.model.current.rawValue)\nSnapshot shows: \(host.model.current.rawValue) (WRONG — mutation landed before async capture)"
        }
        host.model.switchTo(next)
    }

    private func runSyncRace() {
        let captured = host.model.current
        let next = nextItem(after: captured)
        let image = snapshotLiveViewCacheDisplay(host.hostingView)
        host.model.switchTo(next)
        self.raceImage = image
        self.raceLabel = "Captured intent: \(captured.rawValue)\nModel is now: \(next.rawValue)\nSnapshot shows: \(captured.rawValue) (CORRECT — sync capture committed before mutation)"
    }

    // MARK: - Section 4: Benchmark

    private var benchmarkSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Benchmark")
                .font(.title2).bold()
            Text("Runs each approach 50 times. The async live-view variant suspends per iteration so the runloop stays free; the sync approaches block main between iterations. Total wallclock varies; expect ~2-4 s.")
                .font(.caption).foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(benchmarkRunning ? "Running…" : "Run benchmark (50x)") {
                Task { @MainActor in
                    benchmarkRunning = true
                    await runBenchmark(iterations: 50)
                    benchmarkRunning = false
                }
            }
            .disabled(benchmarkRunning)
            ScrollView {
                Text(benchmarkLog.isEmpty ? "(no results yet)" : benchmarkLog)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(height: 220)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(6)
        }
    }

    @MainActor
    private func runBenchmark(iterations: Int) async {
        var lines: [String] = []
        lines.append("Benchmark: \(iterations) iterations per approach")
        lines.append(String(repeating: "-", count: 60))

        let cases: [(String, @MainActor () async -> Void)] = [
            ("Live: cacheDisplay        ", {
                _ = snapshotLiveViewCacheDisplay(self.host.hostingView)
            }),
            ("Live: CALayer.render(in:) ", {
                _ = snapshotLiveViewLayerRender(self.host.hostingView)
            }),
            ("Live: bg-queue async      ", {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    snapshotLiveViewAsync(
                        view: { [weak host = self.host] in host?.hostingView },
                        targetSize: self.snapshotSize
                    ) { _ in
                        cont.resume()
                    }
                }
            }),
            ("ImageRenderer             ", {
                _ = snapshotViaImageRenderer(
                    SampleView().environmentObject(self.host.model),
                    size: self.snapshotSize
                )
            }),
            ("OffscreenWindow per-call  ", {
                _ = snapshotViaOffscreenWindow(
                    SampleView().environmentObject(self.host.model),
                    size: self.snapshotSize
                )
            }),
            ("OffscreenWindow reused    ", {
                _ = self.host.reusedWindowSnapshotter.snapshot(
                    SampleView().environmentObject(self.host.model),
                    size: self.snapshotSize
                )
            }),
        ]

        for (name, work) in cases {
            let start = CFAbsoluteTimeGetCurrent()
            for _ in 0..<iterations {
                await work()
            }
            let elapsed = CFAbsoluteTimeGetCurrent() - start
            let totalMs = elapsed * 1000.0
            let avgMs = totalMs / Double(iterations)
            lines.append(String(format: "%@ total: %7.2f ms   avg: %6.2f ms/iter", name, totalMs, avgMs))
            benchmarkLog = lines.joined(separator: "\n")
            await Task.yield()
        }
    }
}

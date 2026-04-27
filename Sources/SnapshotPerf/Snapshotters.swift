import AppKit
import SwiftUI
import os.signpost

private let signpostLog = OSLog(subsystem: "dev.snapshotperf", category: "snapshot")

// MARK: - Live view: cacheDisplay (sync)

@MainActor
func snapshotLiveViewCacheDisplay(_ view: NSView) -> NSImage? {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "LiveCacheDisplay", signpostID: id)
    defer { os_signpost(.end, log: signpostLog, name: "LiveCacheDisplay", signpostID: id) }

    guard view.bounds.width > 0, view.bounds.height > 0 else { return nil }
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(rep)
    return image
}

// MARK: - Live view: CALayer.render(in:) variation (sync)

@MainActor
func snapshotLiveViewLayerRender(_ view: NSView) -> NSImage? {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "LiveLayerRender", signpostID: id)
    defer { os_signpost(.end, log: signpostLog, name: "LiveLayerRender", signpostID: id) }

    guard view.bounds.width > 0, view.bounds.height > 0 else { return nil }
    // 1x bitmap. cacheDisplay variant uses the view's backing scale; here we pay
    // less per pixel but the result is softer on Retina.
    guard let rep = bitmapRep(size: view.bounds.size),
          let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.cgContext.translateBy(x: 0, y: view.bounds.height)
    ctx.cgContext.scaleBy(x: 1.0, y: -1.0)
    view.layer?.render(in: ctx.cgContext)
    NSGraphicsContext.restoreGraphicsState()

    let image = NSImage(size: view.bounds.size)
    image.addRepresentation(rep)
    return image
}

// MARK: - Live view: bg-queue async variation
//
// Pipeline: bg allocates the bitmap, hops to main for the drawing step, resizes
// back on bg, then delivers the image on main. Mirrors the production-shape
// pipeline in the companion blog post.

func snapshotLiveViewAsync(
    view: @escaping () -> NSView?,
    targetSize: NSSize,
    completion: @escaping (NSImage?) -> Void
) {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "LiveAsync", signpostID: id)

    let bounds: CGRect = Thread.isMainThread
        ? (view()?.bounds ?? .zero)
        : DispatchQueue.main.sync { view()?.bounds ?? .zero }

    guard bounds.width > 0, bounds.height > 0 else {
        os_signpost(.end, log: signpostLog, name: "LiveAsync", signpostID: id)
        completion(nil)
        return
    }

    DispatchQueue.global(qos: .userInitiated).async {
        let resized = createResizedImage(from: view, bounds: bounds, targetSize: targetSize)
        DispatchQueue.main.async {
            os_signpost(.end, log: signpostLog, name: "LiveAsync", signpostID: id)
            completion(resized)
        }
    }
}

private func createResizedImage(
    from view: @escaping () -> NSView?,
    bounds: CGRect,
    targetSize: NSSize
) -> NSImage? {
    guard let rep = bitmapRep(size: bounds.size) else { return nil }
    renderView(view, to: rep, size: bounds.size)
    let image = NSImage(size: bounds.size)
    image.addRepresentation(rep)
    return image.resized(to: targetSize)
}

private func renderView(_ view: @escaping () -> NSView?, to bitmapRep: NSBitmapImageRep, size: CGSize) {
    DispatchQueue.main.sync {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return }
        NSGraphicsContext.current = ctx
        ctx.cgContext.translateBy(x: 0, y: size.height)
        ctx.cgContext.scaleBy(x: 1.0, y: -1.0)
        view()?.layer?.render(in: ctx.cgContext)
    }
}

private func bitmapRep(size: CGSize) -> NSBitmapImageRep? {
    NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width),
        pixelsHigh: Int(size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )
}

// MARK: - ImageRenderer

@MainActor
func snapshotViaImageRenderer<V: View>(_ view: V, size: NSSize) -> NSImage? {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "ImageRenderer", signpostID: id)
    defer { os_signpost(.end, log: signpostLog, name: "ImageRenderer", signpostID: id) }

    let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
    renderer.proposedSize = .init(width: size.width, height: size.height)
    renderer.scale = NSScreen.main?.backingScaleFactor ?? 2.0
    return renderer.nsImage
}

// MARK: - Off-screen NSWindow (per-call alloc)

@MainActor
func snapshotViaOffscreenWindow<V: View>(_ view: V, size: NSSize) -> NSImage? {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "OffscreenWindow", signpostID: id)
    defer { os_signpost(.end, log: signpostLog, name: "OffscreenWindow", signpostID: id) }

    let hostingView = NSHostingView(rootView: view)
    hostingView.frame = NSRect(origin: .zero, size: size)

    let window = NSWindow(
        contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
        styleMask: .borderless,
        backing: .buffered,
        defer: true
    )
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.contentView = hostingView
    window.orderBack(nil)
    hostingView.layoutSubtreeIfNeeded()
    defer { window.close() }

    guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
        return nil
    }
    hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
    let image = NSImage(size: hostingView.bounds.size)
    image.addRepresentation(rep)
    return image
}

// MARK: - Off-screen NSWindow (reused window)

@MainActor
final class ReusedOffscreenWindowSnapshotter {
    private let window: NSWindow

    init(size: NSSize) {
        let w = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -10000, y: -10000), size: size),
            styleMask: .borderless,
            backing: .buffered,
            defer: true
        )
        w.isReleasedWhenClosed = false
        w.alphaValue = 0
        w.level = NSWindow.Level(rawValue: -1)
        w.ignoresMouseEvents = true
        w.isExcludedFromWindowsMenu = true
        w.collectionBehavior = [.transient, .ignoresCycle]
        self.window = w
    }

    func snapshot<V: View>(_ view: V, size: NSSize) -> NSImage? {
        let id = OSSignpostID(log: signpostLog)
        os_signpost(.begin, log: signpostLog, name: "OffscreenWindowReused", signpostID: id)
        defer { os_signpost(.end, log: signpostLog, name: "OffscreenWindowReused", signpostID: id) }

        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(origin: .zero, size: size)
        window.setContentSize(size)
        window.contentView = hostingView
        window.orderBack(nil)
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds) else {
            return nil
        }
        hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        let image = NSImage(size: hostingView.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - NSImage resize helper (bg-thread safe)

extension NSImage {
    func resized(to targetSize: NSSize) -> NSImage {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(targetSize.width),
            pixelsHigh: Int(targetSize.height),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return self }
        rep.size = targetSize

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return self }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        draw(in: NSRect(origin: .zero, size: targetSize),
             from: NSRect(origin: .zero, size: size),
             operation: .copy,
             fraction: 1.0)

        let result = NSImage(size: targetSize)
        result.addRepresentation(rep)
        return result
    }
}

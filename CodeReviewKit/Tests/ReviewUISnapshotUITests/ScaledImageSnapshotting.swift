import AppKit
import SnapshotTesting
import SwiftUI
import Testing

extension Snapshotting where Value == NSViewController, Format == NSImage {
    /// Renders at a pinned scale rather than at whatever backing scale the run happens to
    /// have.
    ///
    /// The library's own strategy asks the view for `bitmapImageRepForCachingDisplay`,
    /// which sizes the bitmap from the window's backing scale factor. Under Xcode that is
    /// a Retina screen and the references came out at 2×; `swift test` has no window and
    /// renders the same points at 1×, so every case fails on a size mismatch — locally and
    /// on the headless CI runner alike. Pinning the scale here is what makes the two runs
    /// agree.
    static func image(
        precision: Float,
        perceptualPrecision: Float,
        size: CGSize,
        scale: CGFloat
    ) -> Snapshotting {
        Snapshotting<NSImage, NSImage>(
            pathExtension: "png",
            diffing: .perceptualImage(precision: precision, perceptualPrecision: perceptualPrecision)
        )
        .pullback { controller in
            MainActor.assumeIsolated {
                let view = controller.view
                view.frame.size = size
                view.pinTheScrollerStyle()
                return view.image(scale: scale)
            }
        }
    }
}

extension View {
    /// The accent the references were recorded at, pinned rather than inherited from the machine
    /// the way the scale and the colour profile below are. Selection and the cursor bar resolve to
    /// `Color.accentColor` (ADR-003), so a contributor whose accent is graphite or red would fail
    /// every case while looking at exactly this app.
    ///
    /// `accentColor(_:)` and not `tint(_:)` — measured: `tint` leaves `Color.accentColor` reading
    /// the system's, and `Color.accentColor` is the one the `Theme` resolves.
    @MainActor
    func pinningTheAccent() -> some View {
        // macOS's own default accent, in the numbers `NSColor.controlAccentColor` reports for it —
        // the same in both appearances, unlike `systemBlue`.
        accentColor(Color(.sRGB, red: 0, green: 0.478_431_4, blue: 1))
    }
}

extension NSView {
    /// The scroller style the references were recorded at, pinned for the accent's reason: a
    /// `TextEditor` builds a scroll view that inherits the machine's, and a legacy scroller takes
    /// its width out of the box beside it (ADR-003).
    ///
    /// After a layout pass and before another, because the scroll views exist only once the
    /// hosting view has laid out, and the width they hand their document is decided in the next one.
    @MainActor
    fileprivate func pinTheScrollerStyle() {
        layoutSubtreeIfNeeded()
        for scrollView in Self.scrollViews(under: self) {
            scrollView.scrollerStyle = .overlay
        }
        layoutSubtreeIfNeeded()
    }

    private static func scrollViews(under view: NSView) -> [NSScrollView] {
        let here = (view as? NSScrollView).map { [$0] } ?? []
        return here + view.subviews.flatMap { scrollViews(under: $0) }
    }

    /// Draws into a bitmap whose pixel dimensions are the point size times `scale`, which
    /// is how `cacheDisplay` learns the scale to draw at — `NSBitmapImageRep` derives it
    /// from the ratio between its pixel count and its `size`.
    ///
    /// `calibratedRGB` rather than `deviceRGB`: the two describe the same colours with
    /// different numbers, and the references carry the Generic RGB profile that AppKit's
    /// own caching bitmap produces. Under `deviceRGB` every pixel is off by a hair and
    /// every case fails while looking identical.
    @MainActor
    fileprivate func image(scale: CGFloat) -> NSImage {
        let size = bounds.size
        let pixelsWide = Int((size.width * scale).rounded())
        let pixelsHigh = Int((size.height * scale).rounded())
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            Issue.record("No \(pixelsWide)×\(pixelsHigh) bitmap could be built to draw the case into.")
            return NSImage(size: size)
        }
        representation.size = size
        cacheDisplay(in: bounds, to: representation)

        let image = NSImage(size: size)
        image.addRepresentation(representation)
        return image.reportingUnlessDrawn(pixelsWide: pixelsWide, pixelsHigh: pixelsHigh)
    }
}

extension NSImage {
    /// Says so where a case drew something other than the pixels it was asked for, rather than
    /// handing it on: the comparison never sees a case recorded for the first time, so
    /// `record: .missing` would commit whatever came back here as that case's reference.
    func reportingUnlessDrawn(pixelsWide: Int, pixelsHigh: Int) -> NSImage {
        let drawn = cgImage(forProposedRect: nil, context: nil, hints: nil)
        if drawn?.width != pixelsWide || drawn?.height != pixelsHigh {
            let actual = drawn.map { "\($0.width)×\($0.height)" } ?? "nothing"
            Issue.record("The case drew \(actual) where \(pixelsWide)×\(pixelsHigh) pixels were expected.")
        }
        return self
    }
}

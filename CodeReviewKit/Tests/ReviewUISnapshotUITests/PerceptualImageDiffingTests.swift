import AppKit
import SnapshotTesting
import Testing

@Suite("Perceptual image diffing")
struct PerceptualImageDiffingTests {
    /// A solid canvas with `differing` pixels painted black, so two of them differ in a known
    /// number of pixels by a known amount.
    static func image(
        width: Int = 100,
        height: Int = 50,
        white: CGFloat = 1,
        differing: Int = 0
    ) -> NSImage {
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            Issue.record("The test's own bitmap could not be built.")
            return NSImage()
        }
        representation.size = NSSize(width: width, height: height)
        let background = NSColor(calibratedRed: white, green: white, blue: white, alpha: 1)
        let mark = NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 1)
        for y in 0..<height {
            for x in 0..<width {
                representation.setColor(background, atX: x, y: y)
            }
        }
        for index in 0..<differing {
            representation.setColor(mark, atX: index % width, y: index / width)
        }
        let image = NSImage(size: representation.size)
        image.addRepresentation(representation)
        return image
    }

    @Test("Identical images match")
    func identicalImagesMatch() {
        let diffing = Diffing<NSImage>.perceptualImage(precision: 1, perceptualPrecision: 0.98)
        #expect(diffing.diffV2(Self.image(), Self.image()) == nil)
    }

    /// The case that aborts the whole run under `SnapshotTesting`'s own comparison on Xcode 27
    /// (pointfreeco/swift-snapshot-testing#1120): a difference large enough to reach the
    /// perceptual path has to come back as a message.
    @Test("A visible difference is reported rather than aborting the run")
    func visibleDifferenceIsReported() throws {
        let diffing = Diffing<NSImage>.perceptualImage(precision: 1, perceptualPrecision: 0.98)
        let difference = try #require(diffing.diffV2(Self.image(), Self.image(differing: 5)))
        #expect(difference.0.contains("less than required"))
        #expect(difference.1.count == 2)
    }

    @Test("A difference below the perceptual threshold still matches")
    func subPerceptualDifferenceMatches() {
        let diffing = Diffing<NSImage>.perceptualImage(precision: 1, perceptualPrecision: 0.98)
        #expect(diffing.diffV2(Self.image(), Self.image(white: 0.998)) == nil)
    }

    @Test("Differing dimensions are reported with both sizes")
    func differingDimensionsAreReported() throws {
        let diffing = Diffing<NSImage>.perceptualImage(precision: 1, perceptualPrecision: 0.98)
        let difference = try #require(diffing.diffV2(Self.image(), Self.image(width: 120)))
        #expect(difference.0.contains("120"))
        #expect(difference.0.contains("100"))
    }
}

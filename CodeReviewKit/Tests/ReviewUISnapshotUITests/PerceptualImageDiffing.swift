import Accelerate
import AppKit
import CoreImage
import SnapshotTesting

extension Diffing where Value == NSImage {
    /// Compares two images by how far apart a human would see their pixels, which is what lets a
    /// hair of sub-pixel antialiasing through without letting a wrong glyph through.
    ///
    /// The library's own `perceptualPrecision` does the same, but hands `CIAreaAverage` a `CGRect`
    /// where CoreImage on Xcode 27 wants a `CIVector`. The `NSException` that raises aborts the
    /// process instead of failing a case, so this counts the same CIE ΔE values on the CPU — the
    /// library's own fallback for machines without Metal. Delete it once
    /// pointfreeco/swift-snapshot-testing#1120 has landed and the pin has moved.
    ///
    /// - Parameters:
    ///   - precision: The fraction of pixels that must match.
    ///   - perceptualPrecision: How close a pixel must be to its reference to count as matching.
    static func perceptualImage(precision: Float, perceptualPrecision: Float) -> Diffing {
        .diff(
            toData: { $0.pngData ?? Data() },
            fromData: { NSImage(data: $0) ?? NSImage() },
            diffV2: { reference, snapshot in
                guard let message = difference(
                    between: reference,
                    and: snapshot,
                    precision: precision,
                    perceptualPrecision: perceptualPrecision
                ) else { return nil }
                return (message, [
                    .data(reference.pngData ?? Data(), name: "reference.png"),
                    .data(snapshot.pngData ?? Data(), name: "failure.png")
                ])
            }
        )
    }

    private static func difference(
        between reference: NSImage,
        and snapshot: NSImage,
        precision: Float,
        perceptualPrecision: Float
    ) -> String? {
        guard let referencePixels = reference.pixels else {
            return "The reference image could not be read."
        }
        guard let snapshotPixels = snapshot.pixels else {
            return "The newly-taken snapshot could not be read."
        }
        guard referencePixels.image.width == snapshotPixels.image.width,
              referencePixels.image.height == snapshotPixels.image.height else {
            return """
                The newly-taken snapshot is \
                \(snapshotPixels.image.width)×\(snapshotPixels.image.height) pixels, \
                the reference \(referencePixels.image.width)×\(referencePixels.image.height).
                """
        }
        if referencePixels.matches(snapshotPixels) { return nil }
        return perceptualDifference(
            between: referencePixels.image,
            and: snapshotPixels.image,
            precision: precision,
            perceptualPrecision: perceptualPrecision
        )
    }

    private static func perceptualDifference(
        between reference: CGImage,
        and snapshot: CGImage,
        precision: Float,
        perceptualPrecision: Float
    ) -> String? {
        let deltaE = CIImage(cgImage: reference)
            .applyingFilter("CILabDeltaE", parameters: ["inputImage2": CIImage(cgImage: snapshot)])
        guard let deltas = deltaE.deltaValues() else {
            return "The newly-taken snapshot could not be compared against its reference."
        }
        let threshold = (1 - perceptualPrecision) * 100
        let failing = deltas.filter { $0 > threshold }
        let matching = 1 - Float(failing.count) / Float(deltas.count)
        guard matching < precision else { return nil }
        let worst = 1 - min((failing.max() ?? 0) / 100, 1)
        return """
            The percentage of pixels that match \(matching) is less than required \(precision)
            The lowest perceptual color precision \(worst) is less than required \(perceptualPrecision)
            """
    }
}

extension NSImage {
    var pngData: Data? {
        guard let image = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let representation = NSBitmapImageRep(cgImage: image)
        representation.size = size
        return representation.representation(using: .png, properties: [:])
    }

    /// Redrawn into a context this file owns, so two images that describe the same pixels with
    /// different backing layouts still compare byte for byte.
    fileprivate var pixels: Pixels? {
        guard let image = cgImage(forProposedRect: nil, context: nil, hints: nil),
              image.width > 0, image.height > 0,
              let space = image.colorSpace,
              let context = CGContext(
                  data: nil,
                  width: image.width,
                  height: image.height,
                  bitsPerComponent: 8,
                  bytesPerRow: image.width * 4,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let data = context.data else { return nil }
        return Pixels(image: image, data: data, count: context.height * context.bytesPerRow, context: context)
    }
}

/// The context is held so its `data` stays allocated for as long as the pixels are read.
private struct Pixels {
    let image: CGImage
    let data: UnsafeMutableRawPointer
    let count: Int
    let context: CGContext

    func matches(_ other: Pixels) -> Bool {
        count == other.count && memcmp(data, other.data, count) == 0
    }
}

extension CIImage {
    /// One CIE ΔE value per pixel, 0 for identical and 100 for opposite.
    ///
    /// Rendered as 16-bit and widened rather than asked for 32 bits directly, because some CPU
    /// renderers do not offer a 32-bit float output format at all.
    fileprivate func deltaValues() -> [Float]? {
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, height > 0,
              var half = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 16),
              var full = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else {
            return nil
        }
        defer {
            half.free()
            full.free()
        }
        let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull()])
        context.render(
            self,
            toBitmap: half.data,
            rowBytes: half.rowBytes,
            bounds: extent,
            format: .Rh,
            colorSpace: nil
        )
        guard vImageConvert_Planar16FtoPlanarF(&half, &full, 0) == kvImageNoError else { return nil }
        // Row by row: `vImage_Buffer` pads each row out to a multiple of 8 bytes, and the padding
        // holds whatever was in that memory.
        return (0..<height).flatMap { row in
            let start = full.data.advanced(by: full.rowBytes * row)
            return (0..<width).map { column in
                start.load(fromByteOffset: column * MemoryLayout<Float>.stride, as: Float.self)
            }
        }
    }
}

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// Writes a capture as an App Store screenshot, and refuses one the store would reject: the
/// wrong size, or an alpha channel, which App Store Connect turns away after `asc` passed it.
enum ScreenshotOutput {
    static let storeWidth = 2304
    static let storeHeight = 1440

    /// `assets/screenshots/en-US/mac` in the checkout this file was built from.
    static let directory = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "assets/screenshots/en-US/mac", directoryHint: .isDirectory)

    @MainActor
    static func write(_ screenshot: XCUIScreenshot, named name: String) throws {
        let capture = try XCTUnwrap(
            CGImageSourceCreateWithData(screenshot.pngRepresentation as CFData, nil)
                .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        )
        // Never resampled: a scaled store screenshot only softens the code it shows.
        XCTAssertEqual(capture.width, storeWidth, "capture is \(capture.width)×\(capture.height)")
        XCTAssertEqual(capture.height, storeHeight, "capture is \(capture.width)×\(capture.height)")

        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: capture.width,
            height: capture.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        let bounds = CGRect(x: 0, y: 0, width: capture.width, height: capture.height)
        context.setFillColor(.white)
        context.fill(bounds)
        context.draw(capture, in: bounds)
        let opaque = try XCTUnwrap(context.makeImage())

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(name).png")
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, opaque, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination), "could not write \(url.path)")

        let written = try XCTUnwrap(
            CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        )
        XCTAssertEqual(written.width, storeWidth)
        XCTAssertEqual(written.height, storeHeight)
        XCTAssertTrue(
            [.none, .noneSkipLast, .noneSkipFirst].contains(written.alphaInfo),
            "\(name).png has an alpha channel"
        )
    }
}

extension XCUIApplication {
    /// Matches the label *or* the value: buttons carry their text as the label, the diff its
    /// whole hunk as one value.
    func waitForVisibleText(_ text: String, timeout: TimeInterval = 30) -> Bool {
        descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", text, text))
            .firstMatch
            .waitForExistence(timeout: timeout)
    }
}

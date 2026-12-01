import AppKit
import SwiftUI
import Testing

@testable import ReviewUI

/// The one thing about a hunk's body no `TestStore` and no reference image can measure: SwiftUI
/// lays a `Text` out at any size and stops *drawing* one past a budget, so a long file's deletion
/// came out as tints and line numbers with no code between them (issue #151).
///
/// Proved by rendering, because rendering is the only place the failure exists — the layout of the
/// blank body was correct to the point.
@Suite("Code view drawing", .serialized)
@MainActor
struct CodeViewDrawProofUITests {
    /// Deliberately spanning the budget rather than sitting either side of it: the widest case is
    /// the one that failed, and the narrow ones are what says the assertion is not vacuous.
    @Test("A body is drawn whatever its size", arguments: [40, 200, 559, 1_400])
    func aBodyOfAnySizeIsDrawn(width: Int) async throws {
        let window = Self.window(hosting: CodeView(Self.input(lines: 1_163, width: width)))
        defer { window.dismiss() }
        try await Task.sleep(for: .milliseconds(600))

        #expect(Self.inkedRows(in: try #require(window.contentView)) > 20)
    }

    /// The split may not move a single row: the tints, the numbers, the cursor strip and the veil
    /// are all drawn at `height / lineCount`, so a body that stacks to another height puts every
    /// one of them under the wrong line.
    @Test("However many pieces it takes, the body is as tall as its lines", arguments: [40, 559, 1_400])
    func theSplitKeepsTheBodysHeight(width: Int) async throws {
        let row = try await Self.settledHeight(of: Self.input(lines: 1, width: width))

        let body = try await Self.settledHeight(of: Self.input(lines: 1_163, width: width))

        #expect(body == row * 1_163)
    }

    /// One text while it fits, and only as many as the budget forces past that — a piece boundary
    /// is what a drag cannot cross, so there may never be one that was not needed.
    @Test("The body is one piece until the budget says otherwise")
    func theBodyIsSplitOnlyAsFarAsTheBudgetForces() {
        let budget = CodeView.drawBudget

        #expect(CodeView.pieceCount(ofTextSized: CGSize(width: 400, height: 16_000), lines: 1_000) == 1)
        #expect(CodeView.pieceCount(ofTextSized: CGSize(width: budget / 16_000, height: 16_000), lines: 1_000) == 1)
        #expect(CodeView.pieceCount(ofTextSized: CGSize(width: budget / 8_000, height: 16_000), lines: 1_000) == 2)
        #expect(CodeView.pieceCount(ofTextSized: CGSize(width: budget / 4_000, height: 16_000), lines: 1_000) == 4)
        // Nothing is measured yet on the first pass, and a body of no size needs no split.
        #expect(CodeView.pieceCount(ofTextSized: .zero, lines: 1_000) == 1)
    }

    /// Every line survives the split, in order — a boundary that swallowed a row would show as a
    /// body one line short of its gutter.
    @Test("The pieces hold every line of the body, in order", arguments: [1, 2, 3, 7, 400])
    func thePiecesHoldEveryLine(pieces: Int) {
        let input = Self.input(lines: 200, width: 20)

        let split = input.pieces(pieces)

        #expect(split.map { String($0.characters) }.joined(separator: "\n") == String(input.text.characters))
        // An empty piece is a `Text("")`, which is not one row tall — the one split that would
        // silently shift every row below it.
        #expect(split.allSatisfy { $0.characters.isEmpty == false })
    }

    // MARK: - Fixtures

    private static func input(lines: Int, width: Int) -> CodeView.Input {
        let body = (0..<lines)
            .map { "l\($0)" + String(repeating: "x", count: max(0, width - 6)) }
            .joined(separator: "\n")
        return CodeView.Input(text: AttributedString(body))
    }

    private static func window(hosting view: some View) -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(
            rootView: ZStack(alignment: .topLeading) {
                Color.white
                view.font(.body.monospaced()).foregroundStyle(.black)
            }
            .frame(width: 600, height: 400, alignment: .topLeading)
            .clipped()
        )
        window.makeKeyAndOrderFront(nil)
        return window
    }

    /// The height the view comes to rest at — read after a render pass, because how many pieces a
    /// body is drawn in is the answer to what it measured of itself.
    private static func settledHeight(of input: CodeView.Input) async throws -> CGFloat {
        let host = NSHostingView(rootView: CodeView(input).font(.body.monospaced()))
        let window = NSWindow(
            contentRect: CGRect(x: -4_000, y: -4_000, width: 600, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.dismiss() }
        try await Task.sleep(for: .milliseconds(400))
        return host.fittingSize.height
    }

    /// How many scanlines of the rendered window carry ink — a drawn body fills nearly all of them,
    /// and a blank one none.
    private static func inkedRows(in view: NSView) -> Int {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return 0 }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.bitmapData else { return 0 }
        var rows = 0
        for row in 0..<rep.pixelsHigh {
            var ink = 0
            for column in stride(from: 0, to: rep.pixelsWide, by: 4) {
                let pixel = data + row * rep.bytesPerRow + column * rep.samplesPerPixel
                if Int(pixel[0]) < 120 { ink += 1 }
            }
            // More than one dark sample, so an anti-aliased edge is not read as a row of code.
            if ink > 1 { rows += 1 }
        }
        return rows
    }
}

import Models
import SourceLexing
import SwiftUI
import Testing

@testable import ReviewUI

/// What the palette has to hold on its own, now that both text surfaces are SwiftUI and no
/// constant spans two type systems any more (ADR-010).
@Suite("Theme")
struct ThemeTests {
    // MARK: - The syntax palette

    @Test("Every token kind is coloured, and the palette says seven different things", arguments: [ColorScheme.light, .dark])
    func everyKindIsColoured(scheme: ColorScheme) {
        let colors = Theme.resolved(for: scheme).colors

        for kind in TokenKind.allCases {
            // Against the pane it is drawn on, because a token the colour of the background is a
            // line the reviewer cannot read at all.
            #expect(colors.token(for: kind) != colors.paneBackground, "\(kind)")
        }

        // Eight kinds, seven colours: a leading-dot member deliberately reads as the value it
        // names. Any *other* pair falling together is a copy-paste in the palette, not a choice.
        #expect(Set(TokenKind.allCases.map(colors.token(for:))).count == 7)
        #expect(colors.token(for: .dotAccess) == colors.token(for: .number))
    }

    @Test("A line with no runs is exactly the line it was before there was a tokenizer")
    func withoutRunsNothingChanges() {
        let colors = Theme.resolved(for: .light).colors

        // The Markdown half of every screen reference rests on this: no runs, no change, so a
        // moved pixel in a non-Swift fixture is a bug rather than a re-record.
        for kind in [DiffLine.Kind.context, .addition, .removal, .noNewline] {
            let attributed = colors.attributedCode("    let x = 1", runs: [], on: kind)
            #expect(String(attributed.characters) == "    let x = 1")
            #expect(attributed.runs.count == 1)
            #expect(attributed.runs.first?.foregroundColor == colors.lineForeground(for: kind))
        }
    }

    @Test("A run colours exactly the text it names, and the gaps keep the line's own colour")
    func runsColourTheirOwnText() {
        let colors = Theme.resolved(for: .light).colors

        let attributed = colors.attributedCode(
            "let x = 1",
            runs: [TokenRun(kind: .keyword, range: 0..<3), TokenRun(kind: .number, range: 8..<9)],
            on: .addition
        )

        let pieces = attributed.runs.map { (String(attributed[$0.range].characters), $0.foregroundColor) }
        #expect(pieces.map(\.0) == ["let", " x = ", "1"])
        #expect(pieces.map(\.1) == [
            colors.token(for: .keyword),
            colors.lineForeground(for: .addition),
            colors.token(for: .number)
        ])
    }

    /// A malformed run may cost a colour. It may never cost a character: the diff pane is the one
    /// place in the app where the text on screen has to be the text in the file.
    @Test(
        "A run out of bounds, out of order or inside a grapheme loses no text",
        arguments: [
            [TokenRun(kind: .keyword, range: 0..<99)],
            [TokenRun(kind: .keyword, range: 40..<44)],
            [TokenRun(kind: .keyword, range: 3..<6), TokenRun(kind: .number, range: 1..<2)],
            [TokenRun(kind: .keyword, range: 0..<3), TokenRun(kind: .number, range: 2..<5)],
            [TokenRun(kind: .string, range: 12..<14)]
        ]
    )
    func malformedRunsKeepTheText(runs: [TokenRun]) {
        let colors = Theme.resolved(for: .light).colors
        // A regional-indicator pair and a combining mark — five UTF-16 units that are two
        // characters, so the offsets inside them are exactly the ones a run must not split.
        let text = "let flag = \"🇩🇪e\u{0301}\""

        #expect(String(colors.attributedCode(text, runs: runs, on: .context).characters) == text)
    }

    // MARK: - What changed inside a line

    /// Two range sets over the same characters, resolved by axis: the lexer owns the foreground and
    /// the comparison owns the background, so neither can overrule the other.
    @Test("A token colour and an intra-line mark stack rather than compete", .tags(.intralineDiff))
    func emphasisAndTokensComposeOnOneLine() {
        let colors = Theme.resolved(for: .light).colors

        let attributed = colors.attributedCode(
            "let x = 1",
            runs: [TokenRun(kind: .keyword, range: 0..<3), TokenRun(kind: .number, range: 8..<9)],
            emphasis: [8..<9],
            on: .addition
        )

        let pieces = attributed.runs.map {
            (String(attributed[$0.range].characters), $0.foregroundColor, $0.backgroundColor)
        }
        #expect(pieces.map(\.0) == ["let", " x = ", "1"])
        #expect(pieces.map(\.1) == [
            colors.token(for: .keyword),
            colors.lineForeground(for: .addition),
            colors.token(for: .number)
        ])
        #expect(pieces.map(\.2) == [nil, nil, colors.emphasisBackground(for: .addition)])
    }

    /// The pane's only unchanged-line guarantee: a context row has no counterpart, so it can never
    /// pick up a fill even if a range reaches it.
    @Test("A context line has no fill to give a mark")
    func contextLinesAreNeverFilled() {
        let colors = Theme.resolved(for: .light).colors

        #expect(colors.emphasisBackground(for: .context) == nil)
        #expect(colors.emphasisBackground(for: .noNewline) == nil)

        let attributed = colors.attributedCode("let x = 1", runs: [], emphasis: [0..<3], on: .context)
        #expect(attributed.runs.allSatisfy { $0.backgroundColor == nil })
    }

    /// The fill has to be findable against the line tint it sits on and readable under the code
    /// foreground, in both appearances — it is the whole signal.
    @Test("The two fills differ from the tints they sit on, in both appearances", arguments: [ColorScheme.light, .dark])
    func theFillsAreDistinct(scheme: ColorScheme) {
        let colors = Theme.resolved(for: scheme).colors

        for kind in [DiffLine.Kind.addition, .removal] {
            let fill = colors.emphasisBackground(for: kind)
            #expect(fill != nil, "\(kind)")
            #expect(fill != colors.lineBackground(for: kind), "\(kind)")
            #expect(fill != colors.gutterBackground(for: kind), "\(kind)")
            #expect(fill != colors.lineForeground(for: kind), "\(kind)")
        }
        #expect(colors.emphasisBackground(for: .addition) != colors.emphasisBackground(for: .removal))
    }

    // MARK: - Label colours (issue #102)

    @Test("A malformed hex falls back to the quiet foreground", .tags(.pullRequestLabels))
    func aMalformedHexFallsBackToTheQuietForeground() {
        let colors = Theme.resolved(for: .light).colors

        #expect(colors.label(hex: "nope") == colors.secondaryForeground)
        #expect(colors.label(hex: "#d73a4a") == colors.secondaryForeground)
    }

    @Test("The same hex resolves to a different colour in each appearance", .tags(.pullRequestLabels))
    func theSameHexDiffersByAppearance() {
        let light = Theme.resolved(for: .light).colors.label(hex: "0b1e3d")
        let dark = Theme.resolved(for: .dark).colors.label(hex: "0b1e3d")

        #expect(light != dark)
    }

    // MARK: - Text size (Settings ▸ Appearance)

    @Test(
        "The callout-based roles move together: code, codeEmphasized, label, paneTitle",
        .tags(.textSizeSetting),
        arguments: [
            (ReviewTextSize.small, Font.TextStyle.subheadline),
            (.standard, .callout),
            (.large, .body),
            (.larger, .title3)
        ]
    )
    func calloutBasedRolesMoveTogether(size: ReviewTextSize, style: Font.TextStyle) {
        let fonts = Theme.resolved(for: .light, textSize: size).fonts
        #expect(fonts.code == Font.system(style).monospaced())
        #expect(fonts.codeEmphasized == Font.system(style).monospaced().weight(.semibold))
        #expect(fonts.label == Font.system(style))
        #expect(fonts.paneTitle == Font.system(style).weight(.semibold))
    }

    @Test(
        "The caption-based roles move together: caption, keycap, progress",
        .tags(.textSizeSetting),
        arguments: [
            (ReviewTextSize.small, Font.TextStyle.caption),
            (.standard, .caption),
            (.large, .subheadline),
            (.larger, .callout)
        ]
    )
    func captionBasedRolesMoveTogether(size: ReviewTextSize, style: Font.TextStyle) {
        let fonts = Theme.resolved(for: .light, textSize: size).fonts
        #expect(fonts.caption == Font.system(style))
        #expect(fonts.keycap == Font.system(style).monospaced())
        #expect(fonts.progress == Font.system(style).monospacedDigit())
    }

    @Test(
        "The banner-based roles move together: banner, bannerEmphasized",
        .tags(.textSizeSetting),
        arguments: [
            (ReviewTextSize.small, Font.TextStyle.footnote),
            (.standard, .subheadline),
            (.large, .callout),
            (.larger, .body)
        ]
    )
    func bannerBasedRolesMoveTogether(size: ReviewTextSize, style: Font.TextStyle) {
        let fonts = Theme.resolved(for: .light, textSize: size).fonts
        #expect(fonts.banner == Font.system(style))
        #expect(fonts.bannerEmphasized == Font.system(style).weight(.semibold))
    }

    @Test(
        "`message` moves along its own table",
        .tags(.textSizeSetting),
        arguments: [
            (ReviewTextSize.small, Font.TextStyle.callout),
            (.standard, .body),
            (.large, .title3),
            (.larger, .title2)
        ]
    )
    func messageMovesAlongItsOwnTable(size: ReviewTextSize, style: Font.TextStyle) {
        #expect(Theme.resolved(for: .light, textSize: size).fonts.message == Font.system(style))
    }

    @Test(
        "`title` moves along its own table, semibold at every step",
        .tags(.textSizeSetting),
        arguments: [
            (ReviewTextSize.small, Font.system(.subheadline).weight(.semibold)),
            (.standard, .headline),
            (.large, Font.system(.title3).weight(.semibold)),
            (.larger, Font.system(.title2).weight(.semibold))
        ]
    )
    func titleMovesAlongItsOwnTable(size: ReviewTextSize, font: Font) {
        #expect(Theme.resolved(for: .light, textSize: size).fonts.title == font)
    }

    @Test("`icon` and `largeIcon` are unchanged at every step", .tags(.textSizeSetting), arguments: ReviewTextSize.allCases)
    func iconsAreUnchangedAtEveryStep(size: ReviewTextSize) {
        let fonts = Theme.resolved(for: .light, textSize: size).fonts
        #expect(fonts.icon == .title)
        #expect(fonts.largeIcon == .largeTitle)
    }

    @Test("Colours are unchanged at every step, in both appearances", .tags(.textSizeSetting), arguments: ReviewTextSize.allCases, [ColorScheme.light, .dark])
    func coloursAreUnchangedAtEveryStep(size: ReviewTextSize, scheme: ColorScheme) {
        let sized = Theme.resolved(for: scheme, textSize: size)
        let standard = Theme.resolved(for: scheme)
        #expect(sized.colors == standard.colors)
    }

    @Test("resolved(for:) is resolved(for:textSize: .standard), and its fonts are today's literals", .tags(.textSizeSetting))
    func resolvedForDefaultsToStandardTextSize() {
        let plain = Theme.resolved(for: .light)
        #expect(plain == Theme.resolved(for: .light, textSize: .standard))

        let fonts = plain.fonts
        #expect(fonts.code == .callout.monospaced())
        #expect(fonts.codeEmphasized == .callout.monospaced().weight(.semibold))
        #expect(fonts.label == .callout)
        #expect(fonts.paneTitle == .callout.weight(.semibold))
        #expect(fonts.caption == .caption)
        #expect(fonts.keycap == .caption.monospaced())
        #expect(fonts.progress == .caption.monospacedDigit())
        #expect(fonts.title == .headline)
        #expect(fonts.message == .body)
        #expect(fonts.banner == .subheadline)
        #expect(fonts.bannerEmphasized == .subheadline.weight(.semibold))
        #expect(fonts.icon == .title)
        #expect(fonts.largeIcon == .largeTitle)
    }
}

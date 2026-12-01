import Testing

@testable import SourceLexing

/// Markdown on the eight kinds that already exist — every row of the mapping, and the three rules
/// that keep it from painting prose. Each case reads the *text* a run covers rather than its
/// offsets, as the configuration lexers' suite does.
@Suite("Markdown syntax", .tags(.markdownSyntax))
struct MarkdownTokenizerTests {
    @Test("A path picks the Markdown lexer by suffix")
    func pathsPickTheLexer() {
        #expect(SourceLanguage(path: "README.md") == .markdown)
        #expect(SourceLanguage(path: "docs/decision-log.markdown") == .markdown)
        #expect(SourceLanguage(path: "Package.swift") == .swift)
    }

    // MARK: - What a line is

    @Test("A heading takes the type colour, marker included")
    func headingsReadAsKeys() {
        let source = "# Title\n\nprose\n\n### Deeper\n"

        #expect(text(of: source, kind: .type) == ["# Title", "### Deeper"])
    }

    @Test("A setext underline belongs to the heading it underlines")
    func setextUnderlinesAreHeadings() {
        let source = "Title\n=====\n"

        #expect(text(of: source, kind: .type) == ["====="])
    }

    @Test("A thematic break takes the marker colour, as YAML's --- does")
    func thematicBreaksAreMarkers() {
        let source = "one\n\n---\n\ntwo\n"

        #expect(text(of: source, kind: .preprocessing) == ["---"])
    }

    @Test("A bullet and an ordered marker are the construct, not the content")
    func listMarkersAreKeywords() {
        let source = "- first\n* second\n+ third\n1. fourth\n2) fifth\n"

        #expect(text(of: source, kind: .keyword) == ["-", "*", "+", "1.", "2)"])
    }

    @Test("A task box belongs to the marker that carries it")
    func taskBoxesBelongToTheMarker() {
        let source = "- [ ] open\n- [x] done\n"

        #expect(text(of: source, kind: .keyword) == ["-", "[ ]", "-", "[x]"])
    }

    @Test("A quoted line is grey end to end")
    func quotesReadAsSomebodyElsesWords() {
        let source = "prose\n> quoted **still grey**\nprose\n"

        #expect(text(of: source, kind: .comment) == ["> quoted **still grey**"])
        #expect(text(of: source, kind: .keyword) == [])
    }

    @Test("A single-line HTML comment is a comment")
    func htmlCommentsAreComments() {
        let source = "before\n<!-- TODO(review): name it -->\nafter\n"

        #expect(text(of: source, kind: .comment) == ["<!-- TODO(review): name it -->"])
    }

    // MARK: - What a line is made of

    @Test("Emphasis takes the keyword colour, markers included, in both spellings")
    func emphasisReadsAsKeyword() {
        let source = "a **bold** and *slanted* and __also__ and _this_ one\n"

        #expect(text(of: source, kind: .keyword) == ["**bold**", "*slanted*", "__also__", "_this_"])
    }

    @Test("Inline code is a literal, backticks included")
    func inlineCodeIsAString() {
        let source = "run `swift test` first\n"

        #expect(text(of: source, kind: .string) == ["`swift test`"])
    }

    @Test("A link's text refers and its target states")
    func linksSplitIntoReferenceAndTarget() {
        let source = "see [the manual](docs/Manual.md) for more\n"

        #expect(text(of: source, kind: .dotAccess) == ["[the manual]"])
        #expect(text(of: source, kind: .string) == ["(docs/Manual.md)"])
    }

    @Test("An image reads as a link, bang included")
    func imagesReadAsLinks() {
        let source = "![alt text](logo.png)\n"

        #expect(text(of: source, kind: .dotAccess) == ["![alt text]"])
        #expect(text(of: source, kind: .string) == ["(logo.png)"])
    }

    @Test("An autolink is a literal target")
    func autolinksAreStrings() {
        let source = "write to <https://example.com> today\n"

        #expect(text(of: source, kind: .string) == ["<https://example.com>"])
    }

    // MARK: - What it refuses to colour

    @Test("A fence line is coloured and the body it opens is not")
    func fencesColourThemselvesAndNothingElse() {
        let source = "```swift\nlet x = 1\n```\n"

        #expect(text(of: source, kind: .preprocessing) == ["```swift", "```"])
        #expect(text(of: source, kind: .keyword) == [])
        #expect(text(of: source, kind: .string) == [])
    }

    @Test("A hunk opening inside a fenced body colours the body as prose rather than guessing")
    func aWindowInsideAFenceIsHonest() {
        // What a hunk cutting into a code block hands the lexer: the opening fence is outside the
        // window, so `# comment` is read as a heading. Coloured as prose is the documented answer —
        // the lexer never carries a construct across a line (`DataTokenizer`'s rule).
        let source = "let x = 1\n```\n"

        #expect(text(of: source, kind: .preprocessing) == ["```"])
    }

    @Test("A lone marker in prose stays prose")
    func unpairedMarkersStayPlain() {
        let source = "2 * 3 is six, a `lone tick and an [unclosed link\n"

        #expect(text(of: source, kind: .keyword) == [])
        #expect(text(of: source, kind: .string) == [])
        #expect(text(of: source, kind: .dotAccess) == [])
    }

    @Test("An escaped marker is a character, not a construct")
    func escapesDisarmMarkers() {
        let source = #"a \*not bold\* and \`not code\` here"#

        #expect(text(of: source, kind: .keyword) == [])
        #expect(text(of: source, kind: .string) == [])
    }

    @Test("Every run stays inside the text and none of them overlap")
    func runsAreWellFormed() {
        let source = "# Title\n\n- **a** `b` [c](d)\n> quoted\n```sh\nraw\n```\n"
        let runs = MarkdownTokenizer.runs(in: source)

        #expect(runs.allSatisfy { $0.range.lowerBound >= 0 && $0.range.upperBound <= source.utf16.count })
        #expect(zip(runs, runs.dropFirst()).allSatisfy { $0.range.upperBound <= $1.range.lowerBound })
    }

    private func text(of source: String, kind: TokenKind) -> [String] {
        let utf16 = Array(source.utf16)
        return MarkdownTokenizer.runs(in: source)
            .filter { $0.kind == kind }
            .map { String(decoding: utf16[$0.range], as: UTF16.self) }
    }
}

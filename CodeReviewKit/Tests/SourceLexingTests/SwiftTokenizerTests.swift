import Testing

@testable import SourceLexing

@Suite("Swift tokenizer", .tags(.swiftSyntax))
struct SwiftTokenizerTests {
    @Test("Keywords, types, calls and numbers are told apart")
    func vocabulary() {
        #expect(
            tokens("let count = Theme(size: 42)") == [
                Token(.keyword, "let"),
                Token(.call, "Theme"),
                Token(.number, "42")
            ]
        )
    }

    @Test("A capitalised identifier is a type unless a paren makes it a call")
    func callBeatsType() {
        #expect(tokens("Theme.resolved") == [Token(.type, "Theme")])
        #expect(tokens("Theme(") == [Token(.call, "Theme")])
    }

    @Test("A leading dot is a member, a dot after an instance is plain code")
    func leadingDotVersusInstanceMember() {
        #expect(tokens(".callout") == [Token(.dotAccess, "callout")])
        #expect(tokens("case .swift:") == [Token(.keyword, "case"), Token(.dotAccess, "swift")])
        #expect(tokens("theme.colors").isEmpty)
        #expect(tokens("values[0].name") == [Token(.number, "0")])
        #expect(tokens("theme.Colors").isEmpty)
    }

    @Test("A call after a dot is still a call")
    func callAfterDot() {
        #expect(tokens("theme.token(for:)") == [Token(.call, "token"), Token(.keyword, "for")])
        #expect(tokens(".padding()") == [Token(.call, "padding")])
    }

    @Test("Attributes and directives are preprocessing")
    func preprocessing() {
        #expect(tokens("@MainActor") == [Token(.preprocessing, "@MainActor")])
        #expect(tokens("#expect(true)") == [Token(.preprocessing, "#expect"), Token(.keyword, "true")])
        #expect(tokens("#if DEBUG") == [Token(.preprocessing, "#if"), Token(.type, "DEBUG")])
        #expect(tokens("#Preview {") == [Token(.preprocessing, "#Preview")])
    }

    @Test("Every number form is one run")
    func numbers() {
        #expect(tokens("1_000") == [Token(.number, "1_000")])
        #expect(tokens("0xFF") == [Token(.number, "0xFF")])
        #expect(tokens("0o755") == [Token(.number, "0o755")])
        #expect(tokens("0b1010") == [Token(.number, "0b1010")])
        #expect(tokens("1e-5") == [Token(.number, "1e-5")])
        #expect(tokens("0x1p3") == [Token(.number, "0x1p3")])
        #expect(tokens("3.14") == [Token(.number, "3.14")])
        // The range operator must not be eaten as a fraction.
        #expect(tokens("1...5") == [Token(.number, "1"), Token(.number, "5")])
    }

    @Test("Line and block comments span their whole extent")
    func comments() {
        #expect(tokens("let x = 1 // trailing") == [
            Token(.keyword, "let"),
            Token(.number, "1"),
            Token(.comment, "// trailing")
        ])
        #expect(tokens("/// doc") == [Token(.comment, "/// doc")])
        #expect(tokens("/* one */ let") == [Token(.comment, "/* one */"), Token(.keyword, "let")])
    }

    @Test("Block comments nest, so the inner close does not end the outer comment")
    func nestedBlockComments() {
        let source = "/* outer /* inner */ still outer */ let"
        #expect(tokens(source) == [
            Token(.comment, "/* outer /* inner */ still outer */"),
            Token(.keyword, "let")
        ])
    }

    @Test("A comment marker inside a string is string, a quote inside a comment is comment")
    func markersDoNotLeak() {
        #expect(tokens(#"let path = "// not a comment""#) == [
            Token(.keyword, "let"),
            Token(.string, #""// not a comment""#)
        ])
        #expect(tokens(#"// he said "hi""#) == [Token(.comment, #"// he said "hi""#)])
        #expect(tokens(#"/* a " quote */"#) == [Token(.comment, #"/* a " quote */"#)])
    }

    @Test("An escaped quote does not close the literal")
    func escapedQuote() {
        #expect(tokens(#""a\"b""#) == [Token(.string, #""a\"b""#)])
    }

    @Test("An interpolated expression is lexed as code between two string runs")
    func interpolation() {
        // Escaped rather than raw so the fixture and its expectations read at one hash level.
        #expect(tokens("let greeting = \"hi \\(Theme(1)) there\"") == [
            Token(.keyword, "let"),
            Token(.string, "\"hi "),
            Token(.call, "Theme"),
            Token(.number, "1"),
            Token(.string, " there\"")
        ])
    }

    @Test("A raw string disables interpolation until the hash count matches")
    func rawString() {
        let single = "#\"literal \\(not) interpolation\"#"
        #expect(tokens(single) == [Token(.string, single)])

        let doubled = "##\"one \"# inside\"##"
        #expect(tokens(doubled) == [Token(.string, doubled)])

        // With the hashes matched the escape is live again.
        #expect(tokens("#\"a \\#(x) b\"#") == [
            Token(.string, "#\"a "),
            Token(.string, " b\"#")
        ])
    }

    @Test("A multiline string swallows the markers it contains")
    func multilineString() {
        let source = """
            let block = \"\"\"
            // not a comment
            a "quote" inside
            \"\"\"
            """
        #expect(tokens(source) == [
            Token(.keyword, "let"),
            Token(.string, "\"\"\"\n// not a comment\na \"quote\" inside\n\"\"\"")
        ])
    }

    @Test("An unterminated multiline string is the state the lex ends in")
    func multilineStringEndState() {
        let result = SwiftTokenizer.runs(in: "let block = \"\"\"\nstill open")
        #expect(result.end == .multilineString(hashes: 0))
        #expect(result.runs.last?.kind == .string)
    }

    @Test("An unterminated block comment is the state the lex ends in")
    func blockCommentEndState() {
        let result = SwiftTokenizer.runs(in: "let x = 1 /* opened")
        #expect(result.end == .blockComment(depth: 1))
    }

    @Test("A single-line string never crosses a line break")
    func unterminatedSingleLineString() {
        let result = SwiftTokenizer.runs(in: "let broken = \"oops\nlet next = 1")
        #expect(result.end == .code)
        #expect(tokens("let broken = \"oops\nlet next = 1") == [
            Token(.keyword, "let"),
            Token(.string, "\"oops"),
            Token(.keyword, "let"),
            Token(.number, "1")
        ])
    }

    @Test("A seeded block comment colours from the first offset")
    func resumesInsideABlockComment() {
        let source = " still commented */ let x = 1"
        let result = SwiftTokenizer.runs(in: source, from: .blockComment(depth: 1))
        #expect(result.end == .code)
        #expect(named(result.runs, in: source) == [
            Token(.comment, " still commented */"),
            Token(.keyword, "let"),
            Token(.number, "1")
        ])
        #expect(result.runs.first?.range.lowerBound == 0)
    }

    @Test("A seeded nested block comment needs both closers")
    func resumesAtDepthTwo() {
        let result = SwiftTokenizer.runs(in: "inner */ outer", from: .blockComment(depth: 2))
        #expect(result.end == .blockComment(depth: 1))
    }

    @Test("A seeded multiline string colours from the first offset")
    func resumesInsideAMultilineString() {
        let source = "still text\n\"\"\"\nlet x = 1"
        let result = SwiftTokenizer.runs(in: source, from: .multilineString(hashes: 0))
        #expect(result.end == .code)
        #expect(named(result.runs, in: source) == [
            Token(.string, "still text\n\"\"\""),
            Token(.keyword, "let"),
            Token(.number, "1")
        ])
        #expect(result.runs.first?.range.lowerBound == 0)
    }

    @Test("An empty text hands its seed straight back")
    func emptyText() {
        for state in [State.code, .blockComment(depth: 1), .multilineString(hashes: 2)] {
            let result = SwiftTokenizer.runs(in: "", from: state)
            #expect(result.runs.isEmpty)
            #expect(result.end == state)
        }
    }

    @Test("Whitespace alone produces nothing")
    func whitespaceOnly() {
        let result = SwiftTokenizer.runs(in: "   \n\t\n")
        #expect(result.runs.isEmpty)
        #expect(result.end == .code)
    }

    @Test("A line of nothing but a multiline delimiter opens a string")
    func bareDelimiterLine() {
        let result = SwiftTokenizer.runs(in: "\"\"\"")
        #expect(named(result.runs, in: "\"\"\"") == [Token(.string, "\"\"\"")])
        #expect(result.end == .multilineString(hashes: 0))
    }

    // MARK: - Entry state

    @Test("A dangling block-comment closer means the text began inside the comment")
    func entryStateDanglingCloser() {
        #expect(SwiftTokenizer.entryState(for: " the rest of a doc */\nlet x = 1") == .blockComment(depth: 1))
    }

    @Test("A closer that opens its line means the text began inside a multiline string")
    func entryStateLeadingCloser() {
        #expect(SwiftTokenizer.entryState(for: "some text\n    \"\"\"\nlet x = 1") == .multilineString(hashes: 0))
    }

    @Test("A delimiter that ends its line is an opener, so the text began in code")
    func entryStateGenuineOpener() {
        #expect(SwiftTokenizer.entryState(for: "let x = \"\"\"\nbody\n\"\"\"\n") == .code)
    }

    @Test("A delimiter alone on its line is ambiguous and read as a closer")
    func entryStateAmbiguousDelimiter() {
        #expect(SwiftTokenizer.entryState(for: "\"\"\"\nlet x = 1") == .multilineString(hashes: 0))
    }

    /// The split style is the one place the ambiguous reading above would be actively harmful:
    /// it would seed a string that has not started, and every line to the real closer — the whole
    /// hunk, usually — would come out inverted. Worse than no pre-scan at all, so it is excluded.
    @Test(
        "A delimiter alone on its line after a token that wants a value is an opener",
        arguments: [
            "XCTAssertEqual(\n    result,\n    \"\"\"\n    a\n    \"\"\"\n)\nlet after = 2",
            "let banner =\n    \"\"\"\n    a\n    \"\"\"\nlet after = 2",
            "f(\n    \"\"\"\n    a\n    \"\"\"\n)",
            "let map = [\n    \"\"\"\n    a\n    \"\"\"\n]",
            "f(\n    label:\n    \"\"\"\n    a\n    \"\"\"\n)"
        ]
    )
    func entryStateSplitStyleOpener(source: String) {
        #expect(SwiftTokenizer.entryState(for: source) == .code)
    }

    /// An implicit return opens the literal under a `{`, which ends a line the way no value-awaiting
    /// token does — the delimiter below it is paired, not dangling.
    @Test(
        "A delimiter alone on its line that a later one closes is an opener",
        arguments: [
            "private static var fragment: QueryFragment {\n    \"\"\"\n    SELECT 1\n    \"\"\"\n}",
            "let s = lines.map { line in\n    \"\"\"\n    \\(line)\n    \"\"\"\n}",
            "func body() -> String {\n    \"\"\"\n    a\n    \"\"\"\n}"
        ]
    )
    func entryStatePairedDelimiterOpens(source: String) {
        #expect(SwiftTokenizer.entryState(for: source) == .code)
    }

    @Test("A delimiter with none below it is the dangling closer the pre-scan looks for")
    func entryStateUnpairedDelimiterCloses() {
        #expect(SwiftTokenizer.entryState(for: "    SELECT 1\n    \"\"\"\n}\nlet x = 1") == .multilineString(hashes: 0))
    }

    @Test("An empty raw multiline literal does not swallow the rest of the window")
    func entryStateEmptyRawMultiline() {
        let source = "let a = ##\"\"\"\n\"\"\"##\n still commented */\nlet b = 1"
        #expect(SwiftTokenizer.entryState(for: source) == .blockComment(depth: 1))
    }

    @Test("Plain code begins in code")
    func entryStatePlainCode() {
        #expect(SwiftTokenizer.entryState(for: "let x = 1\nfunc f() {}") == .code)
        #expect(SwiftTokenizer.entryState(for: "") == .code)
    }

    @Test("A closer inside a comment or a string is not dangling")
    func entryStateIgnoresQuotedClosers() {
        #expect(SwiftTokenizer.entryState(for: "let marker = \"*/\"\n") == .code)
        #expect(SwiftTokenizer.entryState(for: "// ends with */\n") == .code)
        #expect(SwiftTokenizer.entryState(for: "/* a whole comment */\n") == .code)
        #expect(SwiftTokenizer.entryState(for: "let x = \"\"\"\n*/\n\"\"\"\n") == .code)
    }

    @Test("The earlier of the two closers wins")
    func entryStateEarlierCloserWins() {
        #expect(SwiftTokenizer.entryState(for: "*/\n\"\"\"\n") == .blockComment(depth: 1))
        #expect(SwiftTokenizer.entryState(for: "\"\"\"\nlet x = 1\n*/\n") == .multilineString(hashes: 0))
    }

    // MARK: - Invariants

    @Test("Runs stay sorted, disjoint, in bounds and on grapheme boundaries")
    func invariants() {
        let fixture = """
            // a comment with an emoji 👨‍👩‍👧‍👦 and a combining mark é
            let label = "👍🏽 e\u{0301} \\(Theme(0x2A)) done"
            /* block 👀 */
            @MainActor func run() { view.body }
            let block = \"\"\"
            multi 🇩🇪 line é
            \"\"\"
            """
        let result = SwiftTokenizer.runs(in: fixture)
        #expect(result.runs.isEmpty == false)
        expectInvariants(result.runs, over: fixture)

        // The same fixture seeded mid-construct must hold the invariants too.
        expectInvariants(SwiftTokenizer.runs(in: fixture, from: .blockComment(depth: 1)).runs, over: fixture)
        expectInvariants(SwiftTokenizer.runs(in: fixture, from: .multilineString(hashes: 0)).runs, over: fixture)
    }

    @Test("An emoji before a token does not shift the token's offsets")
    func offsetsCountUTF16Units() {
        let source = "// 👍\nlet x = 1"
        let result = SwiftTokenizer.runs(in: source)
        #expect(named(result.runs, in: source) == [
            Token(.comment, "// 👍"),
            Token(.keyword, "let"),
            Token(.number, "1")
        ])
    }

    // MARK: - Nothing may stop the scan advancing

    /// `$` starts an identifier but does not continue one, so it used to leave the scan consuming
    /// nothing and spinning on the same character. The lexer runs on the main actor inside a view
    /// body, which makes that class of bug a permanent freeze rather than a wrong colour — and
    /// `$0` is in twenty files of this repository alone. A hang fails this test by timing out.
    @Test(
        "A shorthand argument, a projected value and a bare sigil each terminate",
        arguments: ["xs.map { $0 + 1 }", "let b = $binding.wrappedValue", "let x = $", "$", "@$", "#$"]
    )
    func aSigilTerminates(source: String) {
        let result = SwiftTokenizer.runs(in: source)

        expectInvariants(result.runs, over: source)
        #expect(result.end == .code)
    }

    @Test("A shorthand argument is one identifier, so its digit is not a number")
    func aShorthandArgumentIsNotANumber() {
        // `map` gets no run of its own: it is an instance member, and a trailing closure is not
        // the call parenthesis. So the only run left is the literal — `$0`'s digit is not one.
        #expect(tokens("xs.map { $0 + 1 }") == [Token(.number, "1")])
        #expect(tokens("let a = $0") == [Token(.keyword, "let")])
    }

    /// Every character that reaches the code branch, whether or not the grammar has a rule for it:
    /// the scan has to end on all of them, because a scanner that consumes nothing hangs the app.
    @Test("No single character can stall the scan")
    func noCharacterStalls() {
        for code in UInt8(33)...UInt8(126) {
            let source = "let x = \(Character(UnicodeScalar(code))) 1"
            _ = SwiftTokenizer.runs(in: source)
            _ = SwiftTokenizer.entryState(for: source)
        }
    }
}

// MARK: - Helpers

private typealias State = SwiftTokenizer.State

/// A run named by the text it covers — the offsets are what the tokenizer promises, but the
/// substring is what makes a failure readable.
private struct Token: Equatable {
    let kind: TokenKind
    let text: String

    init(_ kind: TokenKind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

private func tokens(_ text: String, from state: State = .code) -> [Token] {
    named(SwiftTokenizer.runs(in: text, from: state).runs, in: text)
}

private func named(_ runs: [TokenRun], in text: String) -> [Token] {
    runs.map { Token($0.kind, slice(text, $0.range)) }
}

private func slice(_ text: String, _ range: Range<Int>) -> String {
    guard let lower = characterIndex(in: text, atUTF16Offset: range.lowerBound),
          let upper = characterIndex(in: text, atUTF16Offset: range.upperBound),
          lower <= upper
    else { return "<out of bounds \(range)>" }
    return String(text[lower..<upper])
}

/// `nil` for an offset that is out of range or lands inside a grapheme cluster, which is exactly
/// the boundary guarantee the runs have to keep.
private func characterIndex(in text: String, atUTF16Offset offset: Int) -> String.Index? {
    guard offset >= 0 else { return nil }
    let view = text.utf16
    guard let position = view.index(view.startIndex, offsetBy: offset, limitedBy: view.endIndex) else { return nil }
    return String.Index(position, within: text)
}

private func expectInvariants(
    _ runs: [TokenRun],
    over text: String,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let length = text.utf16.count
    var previousEnd = 0
    for run in runs {
        #expect(run.range.lowerBound >= previousEnd, "runs are sorted and disjoint", sourceLocation: sourceLocation)
        #expect(run.range.lowerBound < run.range.upperBound, "runs are never empty", sourceLocation: sourceLocation)
        #expect(run.range.upperBound <= length, "runs stay inside the text", sourceLocation: sourceLocation)
        #expect(
            characterIndex(in: text, atUTF16Offset: run.range.lowerBound) != nil,
            "a run starts on a grapheme boundary",
            sourceLocation: sourceLocation
        )
        #expect(
            characterIndex(in: text, atUTF16Offset: run.range.upperBound) != nil,
            "a run ends on a grapheme boundary",
            sourceLocation: sourceLocation
        )
        previousEnd = run.range.upperBound
    }
}

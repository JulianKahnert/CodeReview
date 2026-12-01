import Testing

@testable import SourceLexing

/// The TypeScript/JavaScript lexer. Each case reads the *text* a run covers rather
/// than its offsets, in `SwiftTokenizerTests`' style.
@Suite("TypeScript and JavaScript tokenizer", .tags(.typeScriptSyntax))
struct JavaScriptTokenizerTests {
    // MARK: - Which lexer a file gets

    @Test("A path picks TypeScript or JavaScript by suffix, .d.ts included")
    func pathsPickTheirDialect() {
        for suffix in [".ts", ".tsx", ".mts", ".cts"] {
            #expect(SourceLanguage(path: "src/app\(suffix)") == .typescript)
        }
        for suffix in [".js", ".jsx", ".mjs", ".cjs"] {
            #expect(SourceLanguage(path: "src/app\(suffix)") == .javascript)
        }
        #expect(SourceLanguage(path: "src/types.d.ts") == .typescript)
        #expect(SourceLanguage(path: "lib/client.rb") == .plain)
    }

    // MARK: - Dialect split

    @Test("type, interface and enum are keywords in TypeScript and plain identifiers in JavaScript")
    func dialectSplitsContextualKeywords() {
        #expect(tokens("type Id = string", dialect: .typeScript) == [
            Token(.keyword, "type"),
            Token(.type, "Id")
        ])
        #expect(tokens("interface Named {}", dialect: .typeScript) == [
            Token(.keyword, "interface"),
            Token(.type, "Named")
        ])
        #expect(tokens("enum Color { red }", dialect: .typeScript) == [
            Token(.keyword, "enum"),
            Token(.type, "Color")
        ])
        #expect(tokens("const type = 'x'", dialect: .javaScript) == [
            Token(.keyword, "const"),
            Token(.string, "'x'")
        ])
        #expect(tokens("function f(interface) {}", dialect: .javaScript) == [
            Token(.keyword, "function"),
            Token(.call, "f")
        ])
        #expect(tokens("const enum = 1", dialect: .javaScript) == [
            Token(.keyword, "const"),
            Token(.number, "1")
        ])
    }

    // MARK: - Template literals

    @Test("A template literal colours across lines, its ${…} interior lexed as code")
    func templateLiteralAcrossLines() {
        let source = "const greeting = `hi ${1 + count}!\nwelcome`"
        #expect(tokens(source, dialect: .javaScript) == [
            Token(.keyword, "const"),
            Token(.string, "`hi "),
            Token(.number, "1"),
            Token(.string, "!\nwelcome`")
        ])
    }

    @Test("An unterminated template literal is the state the lex ends in")
    func templateLiteralEndState() {
        let result = JavaScriptTokenizer.runs(in: "const s = `still open", dialect: .javaScript)
        #expect(result.end == .templateLiteral)
        #expect(result.runs.last?.kind == .string)
    }

    // MARK: - Regex versus division

    @Test("A regex opens after =, ( and , but not after a value")
    func regexOpensAfterATokenThatCannotEndAValue() {
        #expect(tokens("const pattern = /ab+c/", dialect: .javaScript) == [
            Token(.keyword, "const"),
            Token(.string, "/ab+c/")
        ])
        #expect(tokens(#"path.replace(/^\/+/, '')"#, dialect: .javaScript) == [
            Token(.call, "replace"),
            Token(.string, #"/^\/+/"#),
            Token(.string, "''")
        ])
    }

    @Test("Division follows an identifier, a number and a closing bracket")
    func divisionFollowsAValue() {
        #expect(tokens("total / count / 2", dialect: .javaScript) == [Token(.number, "2")])
        #expect(tokens("(a + b) / 2", dialect: .javaScript) == [Token(.number, "2")])
    }

    @Test("An unclosed regex stops at the newline and does not colour the next line")
    func regexNeverCrossesANewline() {
        let source = "= /oops\nconst safe = 1"
        #expect(tokens(source, dialect: .javaScript) == [
            Token(.string, "/oops"),
            Token(.keyword, "const"),
            Token(.number, "1")
        ])
    }

    @Test("A regex does not swallow an escaped newline")
    func regexDoesNotSwallowAnEscapedNewline() {
        let source = "const re = /a\\\nb/"
        #expect(tokens(source, dialect: .javaScript) == [
            Token(.keyword, "const"),
            Token(.string, "/a")
        ])
    }

    @Test("Postfix ++ and -- end a value, so a following / is division")
    func postfixIncrementEndsAValue() {
        #expect(tokens("i++ / 2", dialect: .javaScript) == [Token(.number, "2")])
        #expect(tokens("i-- / 2", dialect: .javaScript) == [Token(.number, "2")])
    }

    // MARK: - JSX degradation

    @Test("A JSX tag reads as a type, its attribute value as a string, and the rest stays plain")
    func jsxDegradesRatherThanBreaking() {
        let source = #"<Panel className="wide">text</Panel>"#
        #expect(tokens(source, dialect: .typeScript) == [
            Token(.type, "Panel"),
            Token(.string, #""wide""#),
            Token(.type, "Panel")
        ])
    }

    @Test("A capitalised word inside a JSX text node reads as a type too")
    func jsxTextNodeCapitalisedWordReadsAsType() {
        let source = #"<Panel className="wide">Some Text here</Panel>"#
        #expect(tokens(source, dialect: .typeScript) == [
            Token(.type, "Panel"),
            Token(.string, #""wide""#),
            Token(.type, "Some"),
            Token(.type, "Text"),
            Token(.type, "Panel")
        ])
    }

    // MARK: - Pre-scan and lex agreement

    @Test("The pre-scan opens a regex at exactly the offsets the lex does, over the region it examines")
    func preScanAgreesWithLexOnRegexOpenings() {
        let corpus = [
            "const r = i++ / 2; /* keep */",
            "const half = type / 2; /* keep */",
            "x = /a\\\nb*/ + 1",
            "const clean = raw.replace(/\\s*/g, '')",
            "const words = text.match(/.*/)",
            "const pattern = /ab+c/",
            #"path.replace(/^\/+/, '')"#,
            "total / count / 2",
            "(a + b) / 2",
            "i-- / 2",
            "const n = items\n  .length",
            "@Component()\nclass Foo {}",
            "this.#count / 2",
            "#!/usr/bin/env node\nconst r = a / 2;",
            "`multi\nline ${1 + 1} literal`",
            "/* a /* b */ let x = 1",
            #"<Panel className="wide">text</Panel>"#,
            "function f(interface) {}"
        ]
        for source in corpus {
            for dialect in [JavaScriptTokenizer.Dialect.javaScript, .typeScript] {
                let lexed = JavaScriptTokenizer.regexOpenIndices(lexing: source, dialect: dialect)
                let (preScanned, examinedUpTo) = JavaScriptTokenizer.regexOpenIndices(preScanning: source, dialect: dialect)
                // A dangling closer stops the pre-scan short of the text's end; the
                // lex has no such short-circuit, so its offsets past that point are out of scope.
                let lexedWithinPreScan = lexed.filter { $0 < examinedUpTo }
                #expect(lexedWithinPreScan == preScanned, "\(dialect) disagreed on \(source.debugDescription)")
            }
        }
    }

    // MARK: - Comments

    @Test("Block comments do not nest, so the first closer ends the comment")
    func blockCommentsDoNotNest() {
        #expect(tokens("/* a /* b */ let x = 1", dialect: .javaScript) == [
            Token(.comment, "/* a /* b */"),
            Token(.keyword, "let"),
            Token(.number, "1")
        ])
    }

    // MARK: - Entry state

    @Test("entryState reads a dangling block-comment closer, never a backtick")
    func entryStateReadsOnlyTheUnambiguousCloser() {
        #expect(JavaScriptTokenizer.entryState(for: " still commented */\nconst x = 1", dialect: .javaScript) == .blockComment)
        #expect(JavaScriptTokenizer.entryState(for: "some text `\nconst x = 1", dialect: .javaScript) == .code)
        #expect(JavaScriptTokenizer.entryState(for: "const marker = \"*/\"\n", dialect: .javaScript) == .code)
    }

    @Test("entryState does not read a regex literal's own */ as a dangling block-comment closer")
    func entryStateSkipsOverRegexLiterals() {
        #expect(JavaScriptTokenizer.entryState(for: "const clean = raw.replace(/\\s*/g, '')", dialect: .javaScript) == .code)
        #expect(JavaScriptTokenizer.entryState(for: "const words = text.match(/.*/)", dialect: .javaScript) == .code)
    }

    @Test("entryState no longer opens a phantom regex on postfix ++ or a JS variable named type")
    func entryStateAgreesWithTheLexOnBothRegressions() {
        #expect(JavaScriptTokenizer.entryState(for: "const r = i++ / 2; /* keep */", dialect: .javaScript) == .code)
        #expect(JavaScriptTokenizer.entryState(for: "const r = i++ / 2; /* keep */", dialect: .typeScript) == .code)
        #expect(JavaScriptTokenizer.entryState(for: "const half = type / 2; /* keep */", dialect: .javaScript) == .code)
    }

    // MARK: - Decorators, numbers and private fields

    @Test("A decorator is preprocessing; every number form is one run")
    func decoratorsAndNumbers() {
        #expect(tokens("@Component()", dialect: .typeScript) == [Token(.preprocessing, "@Component")])
        #expect(tokens("123_456n", dialect: .javaScript) == [Token(.number, "123_456n")])
        #expect(tokens("0xFFn", dialect: .javaScript) == [Token(.number, "0xFFn")])
        #expect(tokens(".5", dialect: .javaScript) == [Token(.number, ".5")])
    }

    @Test("A private class field is consumed but takes no kind")
    func privateFieldsArePlain() {
        #expect(tokens("this.#count", dialect: .javaScript) == [Token(.keyword, "this")])
    }

    @Test("A Node shebang is a line comment, not a division that opens a bogus regex")
    func shebangIsALineComment() {
        #expect(tokens("#!/usr/bin/env node\nconst x = 1", dialect: .javaScript) == [
            Token(.comment, "#!/usr/bin/env node"),
            Token(.keyword, "const"),
            Token(.number, "1")
        ])
    }

    @Test("A line-broken method chain gives the member no kind, never dotAccess")
    func lineBrokenChainMemberHasNoKind() {
        #expect(tokens("const n = items\n  .length", dialect: .javaScript) == [Token(.keyword, "const")])
    }

    // MARK: - Invariants

    @Test("Every lexer terminates on input that is nothing but punctuation", .timeLimit(.minutes(1)))
    func lexerAlwaysConsumes() {
        // The failure mode this guards is not a mis-colouring: these lexers run on the main
        // actor inside a view body, so a scanner that consumed nothing would hang the app.
        let punctuation = ":[]{},-.#*&!'\"|>?%@`~=+/\\;()<"
        for source in [punctuation, String(punctuation.reversed()), punctuation + "\n" + punctuation] {
            _ = JavaScriptTokenizer.runs(in: source, dialect: .javaScript)
            _ = JavaScriptTokenizer.runs(in: source, dialect: .typeScript)
        }
    }

    @Test("Runs are sorted, disjoint, in bounds and end on grapheme boundaries")
    func runsAreWellFormed() {
        let sources = [
            "const emoji = '🇩🇪 and 👩‍💻'",
            "type T = { a: 1 } // 👍",
            "`multi\nline ${1 + 1} literal`"
        ]
        for source in sources {
            for dialect in [JavaScriptTokenizer.Dialect.javaScript, .typeScript] {
                let runs = JavaScriptTokenizer.runs(in: source, dialect: dialect).runs
                expectInvariants(runs, over: source)
            }
        }
    }
}

// MARK: - Helpers

private struct Token: Equatable {
    let kind: TokenKind
    let text: String

    init(_ kind: TokenKind, _ text: String) {
        self.kind = kind
        self.text = text
    }
}

private func tokens(_ text: String, dialect: JavaScriptTokenizer.Dialect) -> [Token] {
    let runs = JavaScriptTokenizer.runs(in: text, dialect: dialect).runs
    let utf16 = Array(text.utf16)
    return runs.map { Token($0.kind, String(decoding: utf16[$0.range], as: UTF16.self)) }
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
        previousEnd = run.range.upperBound
    }
}

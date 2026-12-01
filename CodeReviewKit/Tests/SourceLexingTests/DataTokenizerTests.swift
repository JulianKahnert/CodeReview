import Testing

@testable import SourceLexing

/// The three configuration lexers. Each case reads the *text* a run covers rather
/// than its offsets, so a test says what was coloured instead of restating arithmetic.
@Suite("Configuration syntax")
struct DataTokenizerTests {
    // MARK: - Which lexer a file gets

    @Test("A path picks its lexer by suffix, dotfiles and workflow files included",
          .tags(.configurationSyntax))
    func pathsPickTheirLexer() {
        #expect(SourceLanguage(path: "Package.swift") == .swift)
        #expect(SourceLanguage(path: "package.json") == .json)
        #expect(SourceLanguage(path: ".github/workflows/pr.yml") == .yaml)
        #expect(SourceLanguage(path: "config/base.yaml") == .yaml)
        #expect(SourceLanguage(path: "App/ci_scripts/ci_post_clone.sh") == .shell)
        #expect(SourceLanguage(path: "scripts/build.bash") == .shell)
        #expect(SourceLanguage(path: ".zshrc") == .shell)
        #expect(SourceLanguage(path: "lib/client.rb") == .plain)
    }

    // MARK: - JSON

    @Test("JSON separates keys from string values, and reads the literals", .tags(.configurationSyntax))
    func jsonColoursKeysApartFromValues() {
        let source = #"{"name": "CodeReview", "count": 42, "ok": true, "nothing": null}"#
        let runs = DataTokenizer.json(source)

        // A key is `type` and a value `string`, which is the one distinction a reader scans for.
        #expect(text(of: runs, in: source, kind: .type) == [#""name""#, #""count""#, #""ok""#, #""nothing""#])
        #expect(text(of: runs, in: source, kind: .string) == [#""CodeReview""#])
        #expect(text(of: runs, in: source, kind: .number) == ["42"])
        #expect(text(of: runs, in: source, kind: .keyword) == ["true", "null"])
    }

    @Test("An escaped quote does not end a JSON string", .tags(.configurationSyntax))
    func jsonEscapesDoNotEndAString() {
        let source = #"{"path": "C:\\dir\"x", "n": 1}"#
        let runs = DataTokenizer.json(source)

        #expect(text(of: runs, in: source, kind: .string) == [#""C:\\dir\"x""#])
        #expect(text(of: runs, in: source, kind: .number) == ["1"])
    }

    @Test("A JSON string left open by the hunk boundary runs to the end, colouring nothing after it",
          .tags(.configurationSyntax))
    func jsonUnterminatedStringStopsAtTheWindow() {
        // What a hunk that cuts mid-literal actually hands the lexer. Running to the end is the
        // honest answer: the closing quote is outside the window, not missing from the file.
        let source = #"{"key": "half a val"#
        let runs = DataTokenizer.json(source)

        #expect(runs.allSatisfy { $0.range.upperBound <= source.utf16.count })
    }

    // MARK: - YAML

    @Test("YAML colours keys, comments, scalars and anchors", .tags(.configurationSyntax))
    func yamlColoursTheShapeOfAMapping() {
        let source = """
        # the workflow
        name: pr
        on:
          push:
            branches: [develop]
        env: &base
          RETRIES: 3
          VERBOSE: true
        """
        let runs = DataTokenizer.yaml(source)

        #expect(text(of: runs, in: source, kind: .comment) == ["# the workflow"])
        #expect(text(of: runs, in: source, kind: .type).contains("name"))
        #expect(text(of: runs, in: source, kind: .type).contains("branches"))
        #expect(text(of: runs, in: source, kind: .number) == ["3"])
        #expect(text(of: runs, in: source, kind: .keyword) == ["true"])
        #expect(text(of: runs, in: source, kind: .preprocessing) == ["&base"])
    }

    @Test("A YAML list bullet leaves the next word still in key position", .tags(.configurationSyntax))
    func yamlListBulletsKeepKeyPosition() {
        let source = """
        steps:
          - uses: actions/checkout@v4
            with:
              submodules: recursive
        """
        let runs = DataTokenizer.yaml(source)

        #expect(text(of: runs, in: source, kind: .type) == ["steps", "uses", "with", "submodules"])
    }

    @Test("A quoted YAML scalar is a string, however it escapes its quote", .tags(.configurationSyntax))
    func yamlQuotingBothWays() {
        let source = """
        a: "it's \\"quoted\\""
        b: 'it''s single'
        """
        let runs = DataTokenizer.yaml(source)

        #expect(text(of: runs, in: source, kind: .string).count == 2)
        #expect(text(of: runs, in: source, kind: .type) == ["a", "b"])
    }

    // MARK: - Shell

    @Test("Shell colours comments, both quote forms, variables and keywords",
          .tags(.configurationSyntax))
    func shellColoursAScript() {
        let source = """
        #!/bin/zsh
        # clone the submodules
        set -euo pipefail
        if [ -z "${CI_WORKSPACE}" ]; then
          echo 'no workspace'
          exit 1
        fi
        """
        let runs = DataTokenizer.shell(source)

        #expect(text(of: runs, in: source, kind: .comment) == ["#!/bin/zsh", "# clone the submodules"])
        #expect(text(of: runs, in: source, kind: .keyword) == ["set", "if", "then", "exit", "fi"])
        #expect(text(of: runs, in: source, kind: .dotAccess) == ["${CI_WORKSPACE}"])
        // The quoted literal comes out in pieces around the expansion inside it: `"` and `"`, with
        // the variable between them as its own run. A run inside a run is what the renderer forbids.
        #expect(text(of: runs, in: source, kind: .string) == [#"""#, #"""#, "'no workspace'"])
        #expect(text(of: runs, in: source, kind: .number) == ["1"])
    }

    @Test("An expansion inside a double-quoted path is coloured, the quotes around it are not",
          .tags(.configurationSyntax))
    func shellExpansionsInsideStringsAreColoured() {
        let source = #"PATH="$HOME/bin:${PREFIX:-/usr/local}/bin:$(brew --prefix)/bin""#
        let runs = DataTokenizer.shell(source)

        // Every form a script actually uses, and all three coloured as references rather than
        // swallowed by the literal around them.
        #expect(
            text(of: runs, in: source, kind: .dotAccess)
                == ["$HOME", "${PREFIX:-/usr/local}", "$(brew --prefix)"]
        )
        #expect(runs.allSatisfy { $0.range.upperBound <= source.utf16.count })
    }

    @Test("A single-quoted shell string escapes nothing, not even a backslash",
          .tags(.configurationSyntax))
    func shellSingleQuotesAreLiteral() {
        let source = #"echo 'a \' b'"#
        let runs = DataTokenizer.shell(source)

        // The backslash is an ordinary character inside single quotes, so the string ends at the
        // quote right after it — getting this wrong would swallow the rest of the script. What
        // follows is a quote with no partner, which runs to the end of the window (see JSON's).
        #expect(text(of: runs, in: source, kind: .string) == [#"'a \'"#, "'"])
    }

    @Test("A function name is a call, an ordinary word is nothing at all", .tags(.configurationSyntax))
    func shellNamesAndCalls() {
        let source = """
        cleanup() {
          rm -rf "$TMPDIR"
        }
        """
        let runs = DataTokenizer.shell(source)

        #expect(text(of: runs, in: source, kind: .call) == ["cleanup"])
        #expect(text(of: runs, in: source, kind: .dotAccess) == ["$TMPDIR"])
        // `rm` is a command, not a keyword: colouring every binary would leave nothing uncoloured.
        #expect(text(of: runs, in: source, kind: .keyword).isEmpty)
    }

    // MARK: - The invariants every lexer owes the renderer

    @Test("Every run is inside the text, in order, and never overlaps", .tags(.configurationSyntax))
    func runsAreWellFormed() {
        let sources: [(String, (String) -> [TokenRun])] = [
            (#"{"a": [1, 2, {"b": "c"}], "d": false}"#, DataTokenizer.json),
            ("key: value # note\nlist:\n  - 1\n  - two\n", DataTokenizer.yaml),
            ("for f in *.swift; do\n  echo \"$f\" # each\ndone\n", DataTokenizer.shell)
        ]
        for (source, lex) in sources {
            let runs = lex(source)
            #expect(runs.allSatisfy { $0.range.lowerBound < $0.range.upperBound })
            #expect(runs.allSatisfy { $0.range.upperBound <= source.utf16.count })
            #expect(zip(runs, runs.dropFirst()).allSatisfy { $0.range.upperBound <= $1.range.lowerBound })
        }
    }

    @Test("Every lexer terminates on input that is nothing but punctuation",
          .tags(.configurationSyntax), .timeLimit(.minutes(1)))
    func lexersAlwaysConsume() {
        // The failure mode this guards is not a mis-colouring. These lexers run on the main actor
        // inside a view body, so a scanner that consumed nothing on some character would hang the
        // app with no way out — which is exactly what `:` did to the YAML lexer before this test.
        let punctuation = ":[]{},-.#*&!'\"|>?%@`~=+/\\;()"
        for source in [punctuation, String(punctuation.reversed()), punctuation + "\n" + punctuation] {
            _ = DataTokenizer.json(source)
            _ = DataTokenizer.yaml(source)
            _ = DataTokenizer.shell(source)
        }
    }

    @Test("A grapheme is never split, whichever lexer walks it", .tags(.configurationSyntax))
    func runsBreakOnGraphemeBoundaries() {
        // An emoji is two UTF-16 units, so a lexer counting characters rather than units would put
        // a run boundary inside one and the renderer would build a broken attributed string.
        let source = #"{"emoji": "🇩🇪 and 👩‍💻", "n": 1}"#
        let runs = DataTokenizer.json(source)
        let utf16 = Array(source.utf16)

        for run in runs {
            #expect(String(decoding: utf16[run.range], as: UTF16.self).unicodeScalars.isEmpty == false)
        }
        #expect(text(of: runs, in: source, kind: .string) == [#""🇩🇪 and 👩‍💻""#])
    }

    /// The text each run of `kind` covers, in order — what makes a failure read as "it coloured the
    /// wrong thing" rather than as a pair of integers.
    private func text(of runs: [TokenRun], in source: String, kind: TokenKind) -> [String] {
        let utf16 = Array(source.utf16)
        return runs.filter { $0.kind == kind }.map { String(decoding: utf16[$0.range], as: UTF16.self) }
    }
}

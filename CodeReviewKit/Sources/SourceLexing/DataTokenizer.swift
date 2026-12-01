import Foundation

/// The lexers for the configuration formats a repository is full of — JSON, YAML and shell.
///
/// One file rather than three, because they are one *kind* of lexer: line-oriented, no construct
/// that outlives a line, and small enough that three of them together are a fraction of
/// ``SwiftTokenizer``. That is also why none of them needs a `State`: a hunk is a window into the
/// middle of a file, and a format whose constructs never cross a line can be lexed from a window
/// without knowing what came before it. Where a format *does* have such a construct — a heredoc, a
/// YAML block scalar — it is deliberately left out rather than half-supported.
///
/// The kinds are ``TokenKind``'s existing ones, not new cases. A new kind means a new colour in both
/// palettes, and these three earn their keep precisely by not being a `Theme` change.
enum DataTokenizer {
    /// Walks `Character`s and carries the UTF-16 offset alongside, exactly as `SwiftTokenizer` does,
    /// so a run can only ever start and end where a grapheme does.
    struct Scanner {
        private let chars: [Character]
        private var index = 0
        private var offset = 0
        private(set) var runs: [TokenRun] = []

        init(_ text: String) {
            chars = Array(text)
        }

        var current: Character? { index < chars.count ? chars[index] : nil }

        func peek(_ ahead: Int = 1) -> Character? {
            let target = index + ahead
            return target < chars.count ? chars[target] : nil
        }

        var isAtEnd: Bool { index >= chars.count }

        /// The offset a run started at, taken before the characters are consumed.
        var mark: Int { offset }

        mutating func advance() {
            guard index < chars.count else { return }
            offset += chars[index].utf16.count
            index += 1
        }

        /// An empty range is dropped rather than emitted, which keeps the non-overlapping invariant
        /// free of zero-width edge cases.
        mutating func emit(_ kind: TokenKind, from start: Int) {
            guard start < offset else { return }
            runs.append(TokenRun(kind: kind, range: start..<offset))
        }

        /// Consumes while `predicate` holds. Answers whether anything was consumed, so a caller can
        /// tell "nothing here" from "something", and no loop can spin on a character it did not eat.
        @discardableResult
        mutating func take(while predicate: (Character) -> Bool) -> Bool {
            let start = offset
            while let character = current, predicate(character) {
                advance()
            }
            return start < offset
        }

        /// Everything up to the next newline, exclusive — what every comment in these three formats
        /// runs to.
        mutating func takeRestOfLine() {
            take { !$0.isNewline }
        }
    }
}

extension Character {
    /// Deliberately not `isNumber`, which is true of other scripts' numerals and of characters no
    /// configuration format would accept as one. `SwiftTokenizer` keeps its own copy of this,
    /// `fileprivate` — the two lexers share no code by design, so that each stays readable on its own.
    fileprivate var isDigit: Bool { isASCII && ("0"..."9").contains(self) }
}

// MARK: - JSON

extension DataTokenizer {
    /// JSON has no comments, no line continuation and no construct that spans a line the lexer has
    /// to remember — so it is the whole grammar, not a subset of it.
    ///
    /// A **key** is coloured as `type` and a string value as `string`: keys are what a reader scans
    /// a configuration file for, and giving them the type colour separates them without inventing a
    /// kind. Which of the two a string is, is decided by what follows it — a `:` makes it a key —
    /// which is the one lookahead this needs.
    static func json(_ text: String) -> [TokenRun] {
        var scanner = Scanner(text)
        while let character = scanner.current {
            switch character {
            case "\"":
                let start = scanner.mark
                scanString(&scanner)
                scanner.emit(isKey(after: scanner) ? .type : .string, from: start)

            case "-", "0"..."9":
                let start = scanner.mark
                scanner.advance()
                scanner.take { $0.isDigit || $0 == "." || $0 == "e" || $0 == "E" || $0 == "+" || $0 == "-" }
                scanner.emit(.number, from: start)

            case "t", "f", "n":
                let start = scanner.mark
                scanner.take { $0.isLetter }
                scanner.emit(.keyword, from: start)

            default:
                scanner.advance()
            }
        }
        return scanner.runs
    }

    /// A double-quoted string, `\"` and every other escape included. An unterminated one runs to the
    /// end of the text rather than to the end of the line: inside a hunk that is the honest answer,
    /// since the closing quote may simply be outside the window.
    private static func scanString(_ scanner: inout Scanner) {
        scanner.advance()
        while let character = scanner.current {
            if character == "\\" {
                scanner.advance()
                scanner.advance()
                continue
            }
            scanner.advance()
            if character == "\"" { return }
        }
    }

    /// Whether the string that just ended is a key — the next thing that is not a space is a colon.
    private static func isKey(after scanner: Scanner) -> Bool {
        var ahead = 0
        while let character = scanner.peek(ahead), character == " " || character == "\t" {
            ahead += 1
        }
        return scanner.peek(ahead) == ":"
    }
}

// MARK: - YAML

extension DataTokenizer {
    private static let yamlScalars: Set<String> = [
        "true", "false", "null", "yes", "no", "on", "off", "True", "False", "Null", "~"
    ]

    /// Keys, quoted strings, comments, numbers, the scalar keywords, and the markers that are not
    /// data — `---`, `...`, `&anchor`, `*alias`, `!!tag`.
    ///
    /// **Block scalars are not supported**, and the omission is the point: `|` and `>` open a region
    /// that runs until the indentation drops, which a hunk-sized window cannot see the start of. A
    /// lexer that guessed would colour a shell script pasted into a YAML file as if it were YAML.
    static func yaml(_ text: String) -> [TokenRun] {
        var scanner = Scanner(text)
        var isAtLineStart = true
        while let character = scanner.current {
            switch character {
            case "#":
                let start = scanner.mark
                scanner.takeRestOfLine()
                scanner.emit(.comment, from: start)

            case "\"", "'":
                let start = scanner.mark
                scanQuoted(&scanner, quote: character)
                scanner.emit(.string, from: start)
                isAtLineStart = false

            case "&", "*", "!":
                let start = scanner.mark
                scanner.advance()
                scanner.take { $0.isLetter || $0.isDigit || $0 == "-" || $0 == "_" || $0 == "!" }
                scanner.emit(.preprocessing, from: start)
                isAtLineStart = false

            case "-" where scanner.peek() == "-" && scanner.peek(2) == "-", "." where scanner.peek() == ".":
                let start = scanner.mark
                scanner.take { $0 == "-" || $0 == "." }
                scanner.emit(.preprocessing, from: start)
                isAtLineStart = false

            default:
                if character.isNewline {
                    scanner.advance()
                    isAtLineStart = true
                    continue
                }
                if character == " " || character == "\t" || character == "-" {
                    // A leading `-` is a list bullet, which leaves the next word still in key
                    // position: `- name: value` has a key exactly where `name: value` does.
                    scanner.advance()
                    continue
                }
                let start = scanner.mark
                let word = scanWord(&scanner)
                guard start < scanner.mark else {
                    // A punctuation character `scanWord` stops at — `:`, `[`, `,` and the rest.
                    // Consumed here rather than left, because a loop that eats nothing is not a
                    // mis-colouring: the lexer runs on the main actor, so it would hang the app.
                    scanner.advance()
                    isAtLineStart = false
                    continue
                }
                if isAtLineStart, scanner.current == ":" {
                    scanner.emit(.type, from: start)
                } else if yamlScalars.contains(word) {
                    scanner.emit(.keyword, from: start)
                } else if word.first?.isDigit == true || (word.first == "-" && word.count > 1) {
                    scanner.emit(.number, from: start)
                }
                isAtLineStart = false
            }
        }
        return scanner.runs
    }

    /// A bare word, up to whatever ends it in a mapping or a sequence.
    private static func scanWord(_ scanner: inout Scanner) -> String {
        var word = ""
        while let character = scanner.current,
              !character.isNewline, character != ":", character != "#", character != ",",
              character != "[", character != "]", character != "{", character != "}" {
            word.append(character)
            scanner.advance()
        }
        return word.trimmingCharacters(in: .whitespaces)
    }

    /// A single-quoted YAML scalar escapes its quote by doubling it; a double-quoted one uses
    /// backslashes. Both run to the end of the text when unterminated, for JSON's reason.
    private static func scanQuoted(_ scanner: inout Scanner, quote: Character) {
        scanner.advance()
        while let character = scanner.current {
            if quote == "\"", character == "\\" {
                scanner.advance()
                scanner.advance()
                continue
            }
            scanner.advance()
            if character == quote {
                guard quote == "'", scanner.current == "'" else { return }
                scanner.advance()
            }
        }
    }
}

// MARK: - Shell

extension DataTokenizer {
    private static let shellKeywords: Set<String> = [
        "if", "then", "elif", "else", "fi", "for", "while", "until", "do", "done", "case", "esac",
        "in", "function", "select", "time", "return", "break", "continue", "exit", "local",
        "export", "readonly", "declare", "typeset", "source", "alias", "unset", "shift", "set",
        "trap", "eval", "exec"
    ]

    /// Comments, both quote forms, variable expansions, numbers and the keywords.
    ///
    /// **Heredocs are not supported.** `<<EOF` opens a region that runs until a line matching its
    /// delimiter, and the delimiter is on the line that opened it — which a hunk starting *inside*
    /// the body has no way to recover. The same reasoning as YAML's block scalars.
    ///
    /// A variable expansion is coloured `dotAccess`: it is the one thing in a shell script that is a
    /// *reference* rather than a literal, which is what that kind already means for `.member`.
    static func shell(_ text: String) -> [TokenRun] {
        var scanner = Scanner(text)
        while let character = scanner.current {
            switch character {
            case "#":
                let start = scanner.mark
                scanner.takeRestOfLine()
                scanner.emit(.comment, from: start)

            case "'":
                // Single quotes are literal through and through — no escapes, not even for `\`.
                let start = scanner.mark
                scanner.advance()
                while let inner = scanner.current {
                    scanner.advance()
                    if inner == "'" { break }
                }
                scanner.emit(.string, from: start)

            case "\"":
                scanDoubleQuoted(&scanner)

            case "$":
                scanExpansion(&scanner)

            default:
                if character.isLetter || character == "_" {
                    let start = scanner.mark
                    var word = ""
                    while let inner = scanner.current, inner.isLetter || inner.isDigit || inner == "_" {
                        word.append(inner)
                        scanner.advance()
                    }
                    if shellKeywords.contains(word) {
                        scanner.emit(.keyword, from: start)
                    } else if scanner.current == "(" {
                        scanner.emit(.call, from: start)
                    }
                    continue
                }
                if character.isDigit {
                    let start = scanner.mark
                    scanner.take { $0.isDigit || $0 == "." }
                    scanner.emit(.number, from: start)
                    continue
                }
                scanner.advance()
            }
        }
        return scanner.runs
    }

    /// A double-quoted string, **split around the expansions inside it**.
    ///
    /// `"$HOME/bin"` is the ordinary way a path is written in a script, and a lexer that swallowed
    /// the whole literal would leave the one part of it that is not literal uncoloured. So the
    /// string is emitted in pieces with the expansion between them: three runs, none overlapping,
    /// which is what the renderer requires — rather than a run inside a run, which it forbids.
    private static func scanDoubleQuoted(_ scanner: inout Scanner) {
        var start = scanner.mark
        scanner.advance()
        while let character = scanner.current {
            if character == "\\" {
                scanner.advance()
                scanner.advance()
                continue
            }
            if character == "$" {
                scanner.emit(.string, from: start)
                scanExpansion(&scanner)
                start = scanner.mark
                continue
            }
            scanner.advance()
            if character == "\"" { break }
        }
        scanner.emit(.string, from: start)
    }

    /// `$VAR`, `${VAR:-default}` and `$(command)` — the one thing in a script that is a *reference*
    /// rather than a literal, which is what `dotAccess` already means for `.member`.
    private static func scanExpansion(_ scanner: inout Scanner) {
        let start = scanner.mark
        scanner.advance()
        switch scanner.current {
        case "{":
            while let inner = scanner.current {
                scanner.advance()
                if inner == "}" { break }
            }

        case "(":
            while let inner = scanner.current {
                scanner.advance()
                if inner == ")" { break }
            }

        default:
            // `$1`, `$@`, `$?` and `$$` are one character each and are expansions too.
            if let character = scanner.current, "@*?$#!-0".contains(character) {
                scanner.advance()
            } else {
                scanner.take { $0.isLetter || $0.isDigit || $0 == "_" }
            }
        }
        scanner.emit(.dotAccess, from: start)
    }
}

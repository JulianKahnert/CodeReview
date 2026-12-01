/// A hand-rolled TypeScript/JavaScript lexer — the second lexer with a `State` and an
/// `entryState(for:)` after ``SwiftTokenizer``, because it is the second language with a
/// construct that outlives a line.
enum JavaScriptTokenizer {
    /// `type`, `interface`, `enum`, `satisfies` and `keyof` are ordinary identifiers in
    /// JavaScript, so the dialect decides which keyword set a scan uses.
    enum Dialect: Equatable, Sendable {
        case javaScript
        case typeScript
    }

    /// Unlike ``SwiftTokenizer/State``, this carries no depth: JavaScript block comments do not
    /// nest.
    enum State: Equatable, Sendable {
        case code
        case blockComment
        case templateLiteral
    }

    /// Lexes `text` and reports the state it ended in, exactly as `SwiftTokenizer.runs` does.
    static func runs(
        in text: String,
        from state: State = .code,
        dialect: Dialect
    ) -> (runs: [TokenRun], end: State) {
        var lexer = Lexer(text: text, dialect: dialect)
        lexer.scan(from: state)
        return (lexer.runs, lexer.end)
    }

    /// What state `text` most likely *began* in, read off a dangling `*/`, using `dialect`'s
    /// keyword set so the pre-scan agrees with the lex that follows it. Never returns
    /// `.templateLiteral`: a backtick is the same character opening and closing, so unlike a
    /// block comment's closer it is not unambiguous evidence.
    static func entryState(for text: String, dialect: Dialect) -> State {
        var scan = CloserScan(text: text, dialect: dialect)
        return scan.detect()
    }

    /// Test-only: the character indices where the lex reads a `/` as opening a regex. A
    /// differential test holds this against ``regexOpenIndices(preScanning:dialect:)`` so the
    /// two scanners cannot silently disagree again.
    static func regexOpenIndices(lexing text: String, dialect: Dialect) -> Set<Int> {
        var lexer = Lexer(text: text, dialect: dialect)
        lexer.scan(from: .code)
        return lexer.regexOpenIndices
    }

    /// Test-only counterpart to ``regexOpenIndices(lexing:dialect:)``, read off the
    /// dangling-closer pre-scan instead of the lex. `examinedUpTo` is where `detect()` stopped —
    /// short of the text's end when it found a dangling closer, which it does not treat as
    /// evidence either way about anything past that point.
    static func regexOpenIndices(
        preScanning text: String, dialect: Dialect
    ) -> (offsets: Set<Int>, examinedUpTo: Int) {
        var scan = CloserScan(text: text, dialect: dialect)
        _ = scan.detect()
        return (scan.regexOpenIndices, scan.index)
    }

    private static let sharedKeywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally", "for", "from",
        "function", "get", "if", "import", "in", "instanceof", "let", "new", "of", "return",
        "set", "static", "super", "switch", "this", "throw", "try", "typeof", "var", "void",
        "while", "with", "yield", "true", "false", "null", "undefined"
    ]

    private static let typeScriptKeywords: Set<String> = [
        "type", "interface", "enum", "namespace", "declare", "module", "abstract", "implements",
        "readonly", "public", "private", "protected", "override", "satisfies", "keyof", "infer",
        "asserts", "is", "unique", "never", "unknown", "any"
    ]

    /// A value on its own: `/` right after one of these reads as division, per the ADR.
    private static let valueKeywords: Set<String> = ["this", "super", "true", "false", "null", "undefined"]

    /// Interpolation recurses, so adversarial input needs a floor, exactly as
    /// `SwiftTokenizer.maxInterpolationDepth` does.
    private static let maxInterpolationDepth = 4

    private static func keywords(for dialect: Dialect) -> Set<String> {
        dialect == .typeScript ? sharedKeywords.union(typeScriptKeywords) : sharedKeywords
    }

    /// A Node shebang is possible only as the text's first two characters — a line comment, not
    /// a private field whose `/` would open a bogus regex. `Lexer.scanCode` and `CloserScan.detect`
    /// both call this before falling through to their own `#` handling.
    private static func isShebang(_ chars: [Character], at index: Int) -> Bool {
        index == 0 && chars.count > 1 && chars[1] == "!"
    }

    /// Whether an identifier spelled `word` ends a value: any non-keyword does, and a keyword
    /// only when it is also a value keyword. `Lexer.scanIdentifier` and `CloserScan.skipIdentifier`
    /// both call this, so a keyword-set mismatch between them cannot recur.
    private static func endsValue(word: String, keywords: Set<String>) -> Bool {
        guard keywords.contains(word) else { return true }
        return valueKeywords.contains(word)
    }

    /// Whether a punctuation token ends a value: a closer does, an opener does not, and `+`/`-`
    /// only in their doubled, postfix form (`++`, `--`). `Lexer.scanCode` and
    /// `CloserScan.skipOther` both call this.
    private static func endsValue(punctuation character: Character, doubled: Bool) -> Bool {
        switch character {
        case ")", "]", "}": true
        case "+", "-": doubled
        default: false
        }
    }

    /// Scans a regex literal from its opening `/` at `start` — body, character class,
    /// `\`-escapes and trailing flags — bailing before an escaped newline rather than
    /// swallowing it. `Lexer.scanRegex` and `CloserScan.detect` both call this, so the two
    /// cannot disagree about where a regex opens or closes.
    private static func scanRegex(_ chars: [Character], from start: Int) -> (end: Int, closed: Bool) {
        var index = start + 1
        var inCharacterClass = false
        while index < chars.count, !chars[index].isNewline {
            let character = chars[index]
            if character == "\\" {
                guard index + 1 < chars.count, !chars[index + 1].isNewline else {
                    return (index, false)
                }
                index += 2
                continue
            }
            if character == "[" {
                inCharacterClass = true
            } else if character == "]" {
                inCharacterClass = false
            } else if character == "/", !inCharacterClass {
                index += 1
                while index < chars.count, "dgimsuvy".contains(chars[index]) {
                    index += 1
                }
                return (index, true)
            }
            index += 1
        }
        return (index, false)
    }

    /// Walks `Character`s and carries the UTF-16 offset alongside, exactly as `SwiftTokenizer`'s
    /// does, so a run can only ever start and end where a grapheme does.
    private struct Lexer {
        private let chars: [Character]
        private let keywords: Set<String>
        private var index = 0
        private var offset = 0
        /// Whether the token just emitted could end a value — an identifier, a number, a
        /// literal, `)`, `]`, `}` or a value keyword. Decides whether the next `/` opens a regex
        /// or reads as division.
        private var lastEndsValue = false
        /// Test-only: where a `/` was read as opening a regex, held against `CloserScan`'s own
        /// record by ``JavaScriptTokenizer/regexOpenIndices(lexing:dialect:)``.
        private(set) var regexOpenIndices: Set<Int> = []

        private(set) var runs: [TokenRun] = []
        private(set) var end: State = .code

        init(text: String, dialect: Dialect) {
            chars = Array(text)
            keywords = JavaScriptTokenizer.keywords(for: dialect)
        }

        mutating func scan(from state: State) {
            switch state {
            case .code:
                break

            case .blockComment:
                scanBlockComment(from: offset)
                guard case .code = end else { return }

            case .templateLiteral:
                scanTemplateLiteral(from: offset, nesting: 0)
                guard case .code = end else { return }
            }
            scanCode(stoppingAtCloseBrace: false, nesting: 0)
        }

        // MARK: - Cursor

        private var current: Character? {
            index < chars.count ? chars[index] : nil
        }

        private func peek(_ ahead: Int) -> Character? {
            let target = index + ahead
            return target < chars.count ? chars[target] : nil
        }

        private mutating func advance() {
            guard index < chars.count else { return }
            offset += chars[index].utf16.count
            index += 1
        }

        private mutating func advance(by count: Int) {
            for _ in 0..<count {
                advance()
            }
        }

        /// An empty range is dropped rather than emitted, which keeps the non-overlapping
        /// invariant free of zero-width edge cases.
        private mutating func emit(_ kind: TokenKind, from start: Int) {
            guard start < offset else { return }
            runs.append(TokenRun(kind: kind, range: start..<offset))
        }

        private mutating func markEnd(_ state: State) {
            guard case .code = end else { return }
            end = state
        }

        // MARK: - Code

        /// Scans until the text runs out or — inside an interpolation — until the `}` that
        /// closes it.
        private mutating func scanCode(stoppingAtCloseBrace: Bool, nesting: Int) {
            var braces = 0
            while let character = current {
                // The lexer runs on the main actor inside a view body, so a branch that eats
                // nothing hangs the app rather than mis-colouring it.
                let entry = index
                defer { if index == entry { advance() } }
                switch character {
                case "/":
                    scanSlash()

                case "'", "\"":
                    scanQuote(character)

                case "`":
                    let start = offset
                    advance()
                    scanTemplateLiteral(from: start, nesting: nesting)
                    guard case .code = end else { return }

                case "@":
                    scanDecorator()

                case "#":
                    if JavaScriptTokenizer.isShebang(chars, at: index) {
                        scanLineComment()
                    } else {
                        // A private class field, reached through an instance — plain code,
                        // exactly as a member reached through a dot is.
                        advance()
                        scanIdentifierBody()
                        lastEndsValue = true
                    }

                case "(", "[":
                    advance()
                    lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: false)

                case ")", "]":
                    advance()
                    lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: false)

                case "+", "-":
                    let doubled = peek(1) == character
                    advance(by: doubled ? 2 : 1)
                    lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: doubled)

                case "{":
                    braces += 1
                    advance()
                    lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: false)

                case "}":
                    if stoppingAtCloseBrace, braces == 0 {
                        advance()
                        return
                    }
                    braces = max(braces - 1, 0)
                    advance()
                    lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: false)

                default:
                    if character.isWhitespace {
                        advance()
                    } else if character.isIdentifierStart {
                        scanIdentifier()
                    } else if character.isASCIIDigit || (character == "." && peek(1)?.isASCIIDigit == true) {
                        scanNumber()
                    } else {
                        advance()
                        lastEndsValue = false
                    }
                }
            }
        }

        /// `//`, `/* */`, a regex or division — decided in that order, and division and regex
        /// both fall through to `default` for the character that follows.
        private mutating func scanSlash() {
            if peek(1) == "/" {
                scanLineComment()
                return
            }
            if peek(1) == "*" {
                let start = offset
                advance(by: 2)
                scanBlockComment(from: start)
                return
            }
            // `</` is always a JSX closing tag in this lexer's absence of a JSX grammar; reading
            // it as a regex opener would swallow the rest of the line.
            let precededByOpenAngle = index > 0 && chars[index - 1] == "<"
            if lastEndsValue || precededByOpenAngle {
                advance()
                lastEndsValue = false
            } else {
                scanRegex()
            }
        }

        // MARK: - Comments

        private mutating func scanLineComment() {
            let start = offset
            while let character = current, !character.isNewline {
                advance()
            }
            emit(.comment, from: start)
        }

        /// Entered with the opening `/*` already consumed. Unlike Swift's, this comment does not
        /// nest, so the first `*/` ends it.
        private mutating func scanBlockComment(from start: Int) {
            while let character = current {
                if character == "*", peek(1) == "/" {
                    advance(by: 2)
                    emit(.comment, from: start)
                    return
                }
                advance()
            }
            emit(.comment, from: start)
            markEnd(.blockComment)
        }

        // MARK: - Strings and regex

        private mutating func scanQuote(_ quote: Character) {
            let start = offset
            advance()
            while let character = current {
                if character.isNewline {
                    emit(.string, from: start)
                    lastEndsValue = false
                    return
                }
                if character == "\\" {
                    advance(by: 2)
                    continue
                }
                if character == quote {
                    advance()
                    emit(.string, from: start)
                    lastEndsValue = true
                    return
                }
                advance()
            }
            emit(.string, from: start)
            lastEndsValue = true
        }

        /// Entered at the first backtick. `${` opens a nested `scanCode` that stops at the
        /// matching `}`, so the literal is emitted in pieces around the interpolation rather than
        /// as one run that would overlap the code inside it.
        private mutating func scanTemplateLiteral(from start: Int, nesting: Int) {
            var segment = start
            while let character = current {
                if character == "\\" {
                    advance(by: 2)
                    continue
                }
                if character == "`" {
                    advance()
                    emit(.string, from: segment)
                    lastEndsValue = true
                    return
                }
                if character == "$", peek(1) == "{", nesting < JavaScriptTokenizer.maxInterpolationDepth {
                    emit(.string, from: segment)
                    advance(by: 2)
                    scanCode(stoppingAtCloseBrace: true, nesting: nesting + 1)
                    guard case .code = end else { return }
                    segment = offset
                    continue
                }
                advance()
            }
            emit(.string, from: segment)
            markEnd(.templateLiteral)
        }

        /// Delegates to the shared regex scan so this lexer and `CloserScan` cannot drift
        /// apart on where a regex opens or closes.
        private mutating func scanRegex() {
            let start = offset
            let entry = index
            regexOpenIndices.insert(entry)
            let (end, closed) = JavaScriptTokenizer.scanRegex(chars, from: entry)
            advance(by: end - entry)
            emit(.string, from: start)
            lastEndsValue = closed
        }

        // MARK: - Markers

        private mutating func scanDecorator() {
            let start = offset
            guard peek(1)?.isIdentifierStart == true else {
                advance()
                lastEndsValue = false
                return
            }
            advance()
            scanIdentifierBody()
            emit(.preprocessing, from: start)
            lastEndsValue = false
        }

        // MARK: - Identifiers

        private mutating func scanIdentifierBody() {
            while let character = current, character.isIdentifierContinuation {
                advance()
            }
        }

        private mutating func scanIdentifier() {
            let start = offset
            let first = index
            advance()
            scanIdentifierBody()
            let word = String(chars[first..<index])

            if keywords.contains(word) {
                emit(.keyword, from: start)
                lastEndsValue = JavaScriptTokenizer.endsValue(word: word, keywords: keywords)
                return
            }
            lastEndsValue = true
            if current == "(" {
                emit(.call, from: start)
                return
            }
            // JavaScript has no leading-dot syntax; anything after a dot is a member reached
            // through an instance, which stays plain.
            if first > 0, chars[first - 1] == "." {
                return
            }
            if word.first?.isUppercase == true {
                emit(.type, from: start)
            }
        }

        // MARK: - Numbers

        private mutating func scanNumber() {
            let start = offset
            if current == "0", let radix = peek(1), "xXoObB".contains(radix) {
                advance(by: 2)
                switch radix {
                case "x", "X": scanDigits(where: \.isHexDigit)
                case "o", "O": scanDigits(where: \.isOctalDigit)
                default: scanDigits(where: \.isBinaryDigit)
                }
                scanBigIntSuffix()
                emit(.number, from: start)
                lastEndsValue = true
                return
            }
            if current == "." {
                advance()
            } else {
                scanDigits(where: \.isASCIIDigit)
                if current == ".", peek(1)?.isASCIIDigit == true {
                    advance()
                }
            }
            scanDigits(where: \.isASCIIDigit)
            scanExponent()
            scanBigIntSuffix()
            emit(.number, from: start)
            lastEndsValue = true
        }

        private mutating func scanDigits(where isDigit: (Character) -> Bool) {
            while let character = current, isDigit(character) || character == "_" {
                advance()
            }
        }

        private mutating func scanExponent() {
            guard let character = current, character == "e" || character == "E" else { return }
            let signed = peek(1) == "+" || peek(1) == "-"
            let lookahead = signed ? 2 : 1
            guard peek(lookahead)?.isASCIIDigit == true else { return }
            advance(by: lookahead)
            scanDigits(where: \.isASCIIDigit)
        }

        private mutating func scanBigIntSuffix() {
            if current == "n" {
                advance()
            }
        }
    }

    /// The dangling-closer pre-scan. It skips over strings, template literals, comments and
    /// regex literals rather than entering them, exactly as `SwiftTokenizer.CloserScan` does — a
    /// `*/` inside one of those is not a dangling closer.
    private struct CloserScan {
        private let chars: [Character]
        private let keywords: Set<String>
        /// Test-only read access: where `detect()` stopped, so a differential test can bound
        /// `Lexer`'s comparable offsets to the region this pre-scan actually examined before it
        /// short-circuited on a dangling closer.
        private(set) var index = 0
        /// The same regex-vs-division test `Lexer.scanSlash` runs: without it, a regex
        /// ending in `*` — `/\s*/`, `/.*/` — reads its own `*/` as a dangling block-comment
        /// closer and inverts the colouring of the whole hunk.
        private var lastEndsValue = false
        /// Test-only: where a `/` was read as opening a regex, held against `Lexer`'s own
        /// record by ``JavaScriptTokenizer/regexOpenIndices(preScanning:dialect:)``.
        private(set) var regexOpenIndices: Set<Int> = []

        init(text: String, dialect: Dialect) {
            chars = Array(text)
            keywords = JavaScriptTokenizer.keywords(for: dialect)
        }

        mutating func detect() -> State {
            while index < chars.count {
                switch chars[index] {
                case "/" where peek(1) == "/":
                    skipLine()

                case "/" where peek(1) == "*":
                    index += 2
                    skipBlockComment()

                case "/" where !lastEndsValue && !precededByOpenAngle:
                    regexOpenIndices.insert(index)
                    let (end, closed) = JavaScriptTokenizer.scanRegex(chars, from: index)
                    index = end
                    lastEndsValue = closed

                case "*" where peek(1) == "/":
                    return .blockComment

                case "#" where JavaScriptTokenizer.isShebang(chars, at: index):
                    skipLine()

                case "\"", "'":
                    skipQuoted(chars[index])

                case "`":
                    skipTemplateLiteral()

                default:
                    skipOther()
                }
            }
            return .code
        }

        private func peek(_ ahead: Int) -> Character? {
            let target = index + ahead
            return target < chars.count ? chars[target] : nil
        }

        /// `</` is always a JSX closing tag in this lexer's absence of a JSX grammar, exactly as
        /// `Lexer.scanSlash` reads it.
        private var precededByOpenAngle: Bool {
            index > 0 && chars[index - 1] == "<"
        }

        private mutating func skipLine() {
            while index < chars.count, !chars[index].isNewline {
                index += 1
            }
        }

        private mutating func skipBlockComment() {
            while index < chars.count {
                if chars[index] == "*", peek(1) == "/" {
                    index += 2
                    return
                }
                index += 1
            }
        }

        private mutating func skipQuoted(_ quote: Character) {
            index += 1
            while index < chars.count, !chars[index].isNewline {
                let character = chars[index]
                index += 1
                if character == "\\" {
                    index += 1
                    continue
                }
                if character == quote {
                    lastEndsValue = true
                    return
                }
            }
            lastEndsValue = false
        }

        /// Treated as opaque from delimiter to delimiter, with no attempt to read `${...}`
        /// inside it — the same "skip over, do not enter" rule as a string's.
        private mutating func skipTemplateLiteral() {
            index += 1
            while index < chars.count {
                let character = chars[index]
                index += 1
                if character == "\\" {
                    index += 1
                    continue
                }
                if character == "`" {
                    lastEndsValue = true
                    return
                }
            }
        }

        /// Punctuation, an identifier or a number — just enough to gauge whether the token that
        /// ends here can end a value, per the same rule `Lexer` applies.
        private mutating func skipOther() {
            let character = chars[index]
            if character.isWhitespace {
                index += 1
                return
            }
            if character.isIdentifierStart {
                skipIdentifier()
                return
            }
            if character.isASCIIDigit {
                index += 1
                lastEndsValue = true
                return
            }
            if character == "+" || character == "-" {
                let doubled = peek(1) == character
                index += doubled ? 2 : 1
                lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: doubled)
                return
            }
            lastEndsValue = JavaScriptTokenizer.endsValue(punctuation: character, doubled: false)
            index += 1
        }

        private mutating func skipIdentifier() {
            let start = index
            index += 1
            while index < chars.count, chars[index].isIdentifierContinuation {
                index += 1
            }
            let word = String(chars[start..<index])
            lastEndsValue = JavaScriptTokenizer.endsValue(word: word, keywords: keywords)
        }
    }
}

private extension Character {
    /// `$` and `_` both start a JavaScript identifier.
    var isIdentifierStart: Bool {
        isLetter || self == "_" || self == "$"
    }

    var isIdentifierContinuation: Bool {
        isLetter || isNumber || self == "_" || self == "$"
    }

    var isASCIIDigit: Bool {
        isASCII && isNumber
    }

    var isOctalDigit: Bool {
        ("0"..."7").contains(self)
    }

    var isBinaryDigit: Bool {
        self == "0" || self == "1"
    }
}

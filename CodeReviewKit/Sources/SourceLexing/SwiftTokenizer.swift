/// A hand-rolled Swift lexer: text in, classified ranges out — no dependency that can fall behind
/// the language, no process to launch, so every grammar corner is an ordinary unit test.
enum SwiftTokenizer {
    /// Where a lex begins or ends. Only a block comment and a multiline string can outlive the
    /// text that opened them, which is what lets a hunk starting mid-construct be seeded and a
    /// later full-file pass carry state from line to line.
    enum State: Equatable, Sendable {
        case code
        case blockComment(depth: Int)
        /// The raw-string `#` count the terminator has to match; 0 for a plain `"""`.
        case multilineString(hashes: Int)
    }

    /// Lexes `text` and reports the state it ended in.
    ///
    /// The runs are sorted by lower bound, never overlap, never leave `text`'s UTF-16 range and
    /// only ever break on a grapheme boundary — the scan walks `Character`s and counts UTF-16
    /// units as it goes, so an emoji or a combining mark can never be split.
    ///
    /// - Parameters:
    ///   - text: The source to lex.
    ///   - state: The construct `text` is assumed to open inside of.
    /// - Returns: The classified runs, and the state `text` ends in.
    static func runs(in text: String, from state: State = .code) -> (runs: [TokenRun], end: State) {
        var lexer = Lexer(text: text)
        lexer.scan(from: state)
        return (lexer.runs, lexer.end)
    }

    /// What state `text` most likely *began* in, read off a closing delimiter that a window into
    /// the middle of a file leaves dangling.
    ///
    /// A hunk that begins inside a construct and shows no closer at all is undetectable and still
    /// mis-colours; the whole-file fix needs the file prefix and rides with the deferred
    /// full-file view.
    ///
    /// - Parameter text: The hunk-sized window to inspect.
    /// - Returns: The state to seed ``runs(in:from:)`` with.
    static func entryState(for text: String) -> State {
        var scan = CloserScan(text: text)
        return scan.detect()
    }

    /// Colouring, not parsing: `get`, `set`, `some` and `any` are keywords only in the right
    /// position, and painting them everywhere is the trade the issue accepts.
    private static let keywords: Set<String> = [
        // Declarations
        "actor", "associatedtype", "class", "deinit", "distributed", "enum", "extension",
        "fileprivate", "func", "import", "init", "inout", "internal", "let", "macro", "open",
        "operator", "package", "precedencegroup", "private", "protocol", "public", "static",
        "struct", "subscript", "typealias", "var",
        // Statements
        "break", "case", "catch", "continue", "default", "defer", "do", "else", "fallthrough",
        "for", "guard", "if", "in", "repeat", "return", "switch", "throw", "where", "while",
        // Expressions and types
        "Any", "Self", "any", "as", "async", "await", "each", "false", "is", "nil", "rethrows",
        "self", "some", "super", "throws", "true", "try",
        // Modifiers — contextual by grammar, coloured unconditionally here
        "borrowing", "consume", "consuming", "convenience", "copy", "didSet", "discard",
        "dynamic", "final", "get", "indirect", "infix", "isolated", "lazy", "mutating",
        "nonisolated", "nonmutating", "optional", "override", "postfix", "prefix", "required",
        "sending", "set", "unowned", "weak", "willSet"
    ]

    /// Interpolation recurses, so adversarial input needs a floor; past it the `\(` reads as an
    /// escape and the rest of the literal stays string, which is what the issue calls sufficient.
    private static let maxInterpolationDepth = 4

    /// Walks `Character`s and carries the UTF-16 offset alongside, so a run can only ever start
    /// and end where a grapheme does.
    private struct Lexer {
        private let chars: [Character]
        private var index = 0
        private var offset = 0

        private(set) var runs: [TokenRun] = []
        private(set) var end: State = .code

        init(text: String) {
            chars = Array(text)
        }

        mutating func scan(from state: State) {
            switch state {
            case .code:
                break

            case let .blockComment(depth):
                scanBlockComment(depth: depth, from: offset)
                guard case .code = end else { return }

            case let .multilineString(hashes):
                scanString(hashes: hashes, isMultiline: true, from: offset, nesting: 0)
                guard case .code = end else { return }
            }
            scanCode(stoppingAtCloseParen: false, nesting: 0)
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

        /// Ends the run at the cursor. An empty range is dropped rather than emitted, which keeps
        /// the non-overlapping invariant free of zero-width edge cases.
        private mutating func emit(_ kind: TokenKind, from start: Int) {
            guard start < offset else { return }
            runs.append(TokenRun(kind: kind, range: start..<offset))
        }

        /// The innermost open construct wins: `State` cannot express nesting, and the innermost
        /// one is what a resumed lex has to continue.
        private mutating func markEnd(_ state: State) {
            guard case .code = end else { return }
            end = state
        }

        private func hasHashRun(_ count: Int, at ahead: Int) -> Bool {
            (0..<count).allSatisfy { peek(ahead + $0) == "#" }
        }

        // MARK: - Code

        /// Scans until the text runs out or — inside an interpolation — until the `)` that closes
        /// it.
        private mutating func scanCode(stoppingAtCloseParen: Bool, nesting: Int) {
            var parens = 0
            while let character = current {
                // The lexer runs on the main actor inside a view body, so a scanner that consumed
                // nothing would not mis-colour a line — it would freeze the app with no way out.
                // Held here rather than trusted of every branch below.
                let entry = index
                defer { if index == entry { advance() } }
                switch character {
                case "/":
                    if peek(1) == "/" {
                        scanLineComment()
                        continue
                    }
                    if peek(1) == "*" {
                        let start = offset
                        advance(by: 2)
                        scanBlockComment(depth: 1, from: start)
                        guard case .code = end else { return }
                        continue
                    }
                    advance()

                case "\"":
                    scanQuote(hashes: 0, from: offset, nesting: nesting)
                    guard case .code = end else { return }

                case "#":
                    scanHash(nesting: nesting)
                    guard case .code = end else { return }

                case "@":
                    scanAttribute()

                case "(":
                    parens += 1
                    advance()

                case ")":
                    if stoppingAtCloseParen, parens == 0 {
                        advance()
                        return
                    }
                    parens = max(parens - 1, 0)
                    advance()

                default:
                    if character.isIdentifierStart {
                        scanIdentifier()
                    } else if character.isASCIIDigit {
                        scanNumber()
                    } else {
                        advance()
                    }
                }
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

        /// Entered with the opening `/*` already consumed. Swift nests block comments, so only the
        /// depth says where this one ends.
        private mutating func scanBlockComment(depth: Int, from start: Int) {
            var remaining = depth
            while let character = current {
                if character == "/", peek(1) == "*" {
                    remaining += 1
                    advance(by: 2)
                    continue
                }
                if character == "*", peek(1) == "/" {
                    remaining -= 1
                    advance(by: 2)
                    if remaining <= 0 {
                        emit(.comment, from: start)
                        return
                    }
                    continue
                }
                advance()
            }
            emit(.comment, from: start)
            markEnd(.blockComment(depth: max(remaining, 1)))
        }

        // MARK: - Strings

        /// Entered at the first `"` of a literal, with any leading `#`s already consumed; `start`
        /// is where those `#`s began, so the run covers the whole delimiter.
        private mutating func scanQuote(hashes: Int, from start: Int, nesting: Int) {
            let isMultiline = peek(1) == "\"" && peek(2) == "\""
            advance(by: isMultiline ? 3 : 1)
            scanString(hashes: hashes, isMultiline: isMultiline, from: start, nesting: nesting)
        }

        private mutating func scanString(hashes: Int, isMultiline: Bool, from start: Int, nesting: Int) {
            var segment = start
            while let character = current {
                // A single-line literal cannot cross a line break, and stopping there keeps one
                // stray quote from painting the rest of the hunk as string.
                if !isMultiline, character.isNewline {
                    emit(.string, from: segment)
                    return
                }

                if character == "\\", hasHashRun(hashes, at: 1) {
                    let marker = 1 + hashes
                    if peek(marker) == "(", nesting < SwiftTokenizer.maxInterpolationDepth {
                        emit(.string, from: segment)
                        advance(by: marker + 1)
                        scanCode(stoppingAtCloseParen: true, nesting: nesting + 1)
                        guard case .code = end else { return }
                        segment = offset
                        continue
                    }
                    // The escapee goes with the escape, so `\"` never closes the literal — but a
                    // line break is never escapable, and swallowing one would let a stray
                    // backslash paint the rest of the hunk as string.
                    if !isMultiline, peek(marker)?.isNewline ?? true {
                        emit(.string, from: segment)
                        return
                    }
                    advance(by: marker + 1)
                    continue
                }

                if character == "\"", closesLiteral(hashes: hashes, isMultiline: isMultiline) {
                    advance(by: (isMultiline ? 3 : 1) + hashes)
                    emit(.string, from: segment)
                    return
                }

                advance()
            }
            emit(.string, from: segment)
            if isMultiline {
                markEnd(.multilineString(hashes: hashes))
            }
        }

        private func closesLiteral(hashes: Int, isMultiline: Bool) -> Bool {
            let quotes = isMultiline ? 3 : 1
            guard (0..<quotes).allSatisfy({ peek($0) == "\"" }) else { return false }
            return hasHashRun(hashes, at: quotes)
        }

        // MARK: - Markers

        /// `#` is the one character that starts two different things: a raw string when a quote
        /// follows the hashes, a compiler directive when an identifier does.
        private mutating func scanHash(nesting: Int) {
            let start = offset
            var hashes = 0
            while peek(hashes) == "#" {
                hashes += 1
            }
            if peek(hashes) == "\"" {
                advance(by: hashes)
                scanQuote(hashes: hashes, from: start, nesting: nesting)
                return
            }
            if hashes == 1, peek(1)?.isIdentifierStart == true {
                advance()
                scanIdentifierBody()
                emit(.preprocessing, from: start)
                return
            }
            advance(by: hashes)
        }

        private mutating func scanAttribute() {
            let start = offset
            guard peek(1)?.isIdentifierStart == true else {
                advance()
                return
            }
            advance()
            scanIdentifierBody()
            emit(.preprocessing, from: start)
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
            // The first character unconditionally: `$` starts an identifier but does not continue
            // one, so leaving it to the body loop would consume nothing and hang the scan.
            advance()
            scanIdentifierBody()
            let word = String(chars[first..<index])

            if SwiftTokenizer.keywords.contains(word) {
                emit(.keyword, from: start)
                return
            }
            if current == "(" {
                emit(.call, from: start)
                return
            }
            // Anything after a dot is a member, and a member reached through an instance is plain
            // code — never the capitalised-identifier type heuristic below.
            if first > 0, chars[first - 1] == "." {
                if isLeadingDot(at: first) {
                    emit(.dotAccess, from: start)
                }
                return
            }
            if word.first?.isUppercase == true {
                emit(.type, from: start)
            }
        }

        /// `.callout` and `foo.bar` are the same shape one character apart: a dot with nothing to
        /// its left that could own the member is leading-dot syntax, where the type is inferred.
        private func isLeadingDot(at first: Int) -> Bool {
            guard first > 1 else { return true }
            let owner = chars[first - 2]
            return !(owner.isIdentifierContinuation || owner == ")" || owner == "]" || owner == "?")
        }

        // MARK: - Numbers

        private mutating func scanNumber() {
            let start = offset
            if current == "0", let radix = peek(1) {
                switch radix {
                case "x", "X":
                    advance(by: 2)
                    scanDigits(where: \.isHexDigit)
                    if current == ".", peek(1)?.isHexDigit == true {
                        advance()
                        scanDigits(where: \.isHexDigit)
                    }
                    scanExponent(markers: ["p", "P"])
                    emit(.number, from: start)
                    return

                case "o", "O":
                    advance(by: 2)
                    scanDigits(where: \.isOctalDigit)
                    emit(.number, from: start)
                    return

                case "b", "B":
                    advance(by: 2)
                    scanDigits(where: \.isBinaryDigit)
                    emit(.number, from: start)
                    return

                default:
                    break
                }
            }
            scanDigits(where: \.isASCIIDigit)
            // `1...5` must stay two numbers around an operator, so a fraction needs a real digit.
            if current == ".", peek(1)?.isASCIIDigit == true {
                advance()
                scanDigits(where: \.isASCIIDigit)
            }
            scanExponent(markers: ["e", "E"])
            emit(.number, from: start)
        }

        private mutating func scanDigits(where isDigit: (Character) -> Bool) {
            while let character = current, isDigit(character) || character == "_" {
                advance()
            }
        }

        private mutating func scanExponent(markers: Set<Character>) {
            guard let character = current, markers.contains(character) else { return }
            let signed = peek(1) == "+" || peek(1) == "-"
            let lookahead = signed ? 2 : 1
            guard peek(lookahead)?.isASCIIDigit == true else { return }
            advance(by: lookahead)
            scanDigits(where: \.isASCIIDigit)
        }
    }

    /// The dangling-closer pre-scan. It reads a delimiter that closes something the text never
    /// opened, so it deliberately never enters the constructs it is looking for the end of.
    private struct CloserScan {
        private let chars: [Character]
        private var index = 0
        /// Where the last `"""` starts, or -1. Read once so the pairing test below stays O(1).
        private let lastDelimiter: Int

        init(text: String) {
            let chars = Array(text)
            self.chars = chars
            var last = -1
            var scan = chars.count - 3
            while scan >= 0 {
                if chars[scan] == "\"", chars[scan + 1] == "\"", chars[scan + 2] == "\"" {
                    last = scan
                    break
                }
                scan -= 1
            }
            lastDelimiter = last
        }

        /// Left to right, so the first delimiter found is by construction the earlier one.
        mutating func detect() -> State {
            while index < chars.count {
                switch chars[index] {
                case "/" where peek(1) == "/":
                    skipLine()

                case "/" where peek(1) == "*":
                    index += 2
                    skipBlockComment()

                case "*" where peek(1) == "/":
                    return .blockComment(depth: 1)

                case "#":
                    var hashes = 0
                    while peek(hashes) == "#" {
                        hashes += 1
                    }
                    index += hashes
                    if index < chars.count, chars[index] == "\"", let found = skipString(hashes: hashes) {
                        return found
                    }

                case "\"":
                    if let found = skipString(hashes: 0) {
                        return found
                    }

                default:
                    index += 1
                }
            }
            return .code
        }

        private func peek(_ ahead: Int) -> Character? {
            let target = index + ahead
            return target < chars.count ? chars[target] : nil
        }

        private func hasHashRun(_ count: Int, at ahead: Int) -> Bool {
            (0..<count).allSatisfy { peek(ahead + $0) == "#" }
        }

        /// Consumes a literal, unless its `"""` turns out to be a closer — which is the finding.
        private mutating func skipString(hashes: Int) -> State? {
            let isMultiline = peek(1) == "\"" && peek(2) == "\""
            if isMultiline, hashes == 0, opensItsLine() {
                return .multilineString(hashes: 0)
            }
            // `detect` consumed the hash run already; adding it again skips into the literal's body.
            index += isMultiline ? 3 : 1
            while index < chars.count {
                let character = chars[index]
                if !isMultiline, character.isNewline {
                    return nil
                }
                // Interpolation is skipped rather than entered: staying inside the literal is what
                // keeps a `*/` or a `"""` in interpolated text from reading as a dangling closer.
                if character == "\\", hasHashRun(hashes, at: 1) {
                    index += hashes + 2
                    continue
                }
                if character == "\"", (0..<(isMultiline ? 3 : 1)).allSatisfy({ peek($0) == "\"" }),
                   hasHashRun(hashes, at: isMultiline ? 3 : 1) {
                    index += (isMultiline ? 3 : 1) + hashes
                    return nil
                }
                index += 1
            }
            return nil
        }

        /// Swift puts the opener last on its line and the closer first on its, so a `"""` that
        /// opens its line is a closer. Alone on the line it is formally both; read as a closer,
        /// because every literal has exactly one and it is nearly always alone. Two exceptions,
        /// where reading it as a closer would not merely miss the mitigation but invert the
        /// colouring of the whole hunk:
        /// - the split style, where the line above ends on a token that cannot end a statement
        /// - a delimiter another one below it closes — a paired `"""` opened its literal
        private func opensItsLine() -> Bool {
            var scan = index - 1
            while scan >= 0, !chars[scan].isNewline {
                if !chars[scan].isWhitespace {
                    return false
                }
                scan -= 1
            }
            return !awaitsAValue(above: scan) && lastDelimiter <= index
        }

        /// Whether the nearest non-blank line above ends on something that demands the value the
        /// next line carries: `result,` · `f(` · `= ` · `[` · `label:`.
        private func awaitsAValue(above newline: Int) -> Bool {
            var scan = newline
            while scan >= 0 {
                let character = chars[scan]
                if !character.isWhitespace {
                    return "=,([:".contains(character)
                }
                scan -= 1
            }
            return false
        }

        private mutating func skipLine() {
            while index < chars.count, !chars[index].isNewline {
                index += 1
            }
        }

        private mutating func skipBlockComment() {
            var depth = 1
            while index < chars.count {
                if chars[index] == "/", peek(1) == "*" {
                    depth += 1
                    index += 2
                    continue
                }
                if chars[index] == "*", peek(1) == "/" {
                    depth -= 1
                    index += 2
                    if depth == 0 {
                        return
                    }
                    continue
                }
                index += 1
            }
        }
    }
}

private extension Character {
    /// `$` is here for `$0` and for a projected value, both of which read as one identifier.
    var isIdentifierStart: Bool {
        isLetter || self == "_" || self == "$"
    }

    var isIdentifierContinuation: Bool {
        isLetter || isNumber || self == "_"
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

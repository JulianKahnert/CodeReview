/// Markdown on the kinds ``TokenKind`` already has: a heading takes the **key** colour for a YAML
/// key's reason, emphasis the keyword colour because a run carries no weight to show it with, and a
/// link's text the member colour — the one thing in a document that refers instead of stating.
///
/// Line-oriented like ``DataTokenizer``, and for its reason: a hunk is a window into the middle of a
/// file, so nothing may outlive the line it starts on. A fenced block's body is read as prose rather
/// than guessed at, exactly as a heredoc and a YAML block scalar are left alone.
enum MarkdownTokenizer {
    static func runs(in text: String) -> [TokenRun] {
        var runs: [TokenRun] = []
        var base = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            append(Line(String(line)), at: base, into: &runs)
            base += line.utf16.count + 1
        }
        return runs
    }

    /// One line's characters with the UTF-16 offset of each, so a run can only start and end where a
    /// grapheme does — `DataTokenizer.Scanner`'s guarantee, in the shape a paired marker needs.
    private struct Line {
        let chars: [Character]
        /// Where each character begins; one entry longer than `chars`, so a range's end resolves too.
        let offsets: [Int]

        init(_ text: String) {
            chars = Array(text)
            var running = [0]
            running.reserveCapacity(chars.count + 1)
            for character in chars {
                running.append(running[running.count - 1] + character.utf16.count)
            }
            offsets = running
        }

        var endIndex: Int { chars.count }

        func character(_ index: Int) -> Character? {
            chars.indices.contains(index) ? chars[index] : nil
        }

        func text(_ range: Range<Int>) -> String { String(chars[range]) }

        /// How many `character`s start at `index`.
        func runLength(of character: Character, from index: Int) -> Int {
            var length = 0
            while self.character(index + length) == character { length += 1 }
            return length
        }

        /// The first `character` at or after `index`, ignoring what it is nested in — a line's
        /// constructs never nest deeply enough here for that to matter.
        func firstIndex(of character: Character, after index: Int) -> Int? {
            (index..<endIndex).first { chars[$0] == character }
        }

        /// The first run of exactly `length` `marker`s after `index`, which is what closes a span
        /// opened by the same number of them.
        func closingRun(of marker: Character, length: Int, after index: Int) -> Int? {
            var cursor = index
            while cursor < endIndex {
                guard chars[cursor] == marker else {
                    cursor += 1
                    continue
                }
                let found = runLength(of: marker, from: cursor)
                if found == length { return cursor }
                cursor += found
            }
            return nil
        }
    }

    private static func append(_ line: Line, at base: Int, into runs: inout [TokenRun]) {
        var cursor = line.chars.prefix { $0 == " " || $0 == "\t" }.count
        guard cursor < line.endIndex else { return }

        if let kind = wholeLineKind(of: line, from: cursor) {
            emit(kind, cursor..<line.endIndex, of: line, at: base, into: &runs)
            return
        }
        if let marker = listMarker(of: line, from: cursor) {
            emit(.keyword, cursor..<marker, of: line, at: base, into: &runs)
            cursor = marker
            if let box = taskBox(of: line, from: cursor) {
                emit(.keyword, box, of: line, at: base, into: &runs)
                cursor = box.upperBound
            }
        }
        inline(line, from: cursor, at: base, into: &runs)
    }

    // MARK: - What a line is

    /// The shapes that claim their whole line, `nil` for a line of prose.
    private static func wholeLineKind(of line: Line, from start: Int) -> TokenKind? {
        guard let first = line.character(start) else { return nil }
        switch first {
        case "#":
            let hashes = line.runLength(of: "#", from: start)
            let after = line.character(start + hashes)
            return hashes <= 6 && (after == nil || after == " ") ? .type : nil

        case ">":
            return .comment

        case "`", "~":
            return line.runLength(of: first, from: start) >= 3 ? .preprocessing : nil

        // A `---` reads as a break rather than as a setext underline: the two are spelled alike, and
        // the break is the one that also appears where no heading precedes it.
        case "-", "*", "_":
            return isBreak(line, of: first, from: start) ? .preprocessing : nil

        case "=":
            return isBreak(line, of: "=", from: start) ? .type : nil

        case "<":
            let body = line.text(start..<line.endIndex)
            return body.hasPrefix("<!--") && body.hasSuffix("-->") ? .comment : nil

        default:
            return nil
        }
    }

    /// Three or more of `marker` and nothing else but spaces.
    private static func isBreak(_ line: Line, of marker: Character, from start: Int) -> Bool {
        var count = 0
        for index in start..<line.endIndex {
            switch line.chars[index] {
            case marker: count += 1
            case " ", "\t": continue
            default: return false
            }
        }
        return count >= 3
    }

    /// Where the bullet or the ordered marker ends, `nil` where the line carries neither.
    private static func listMarker(of line: Line, from start: Int) -> Int? {
        guard let first = line.character(start) else { return nil }
        if first == "-" || first == "*" || first == "+" {
            return line.character(start + 1) == " " ? start + 1 : nil
        }
        guard first.isASCIIDigit else { return nil }
        var index = start
        while line.character(index)?.isASCIIDigit == true { index += 1 }
        guard let punctuation = line.character(index), punctuation == "." || punctuation == ")",
              line.character(index + 1) == " " else { return nil }
        return index + 1
    }

    /// `[ ]` or `[x]` behind a bullet, which belongs to the marker rather than to the text.
    private static func taskBox(of line: Line, from start: Int) -> Range<Int>? {
        var index = start
        while line.character(index) == " " { index += 1 }
        guard line.character(index) == "[",
              let mark = line.character(index + 1), mark == " " || mark == "x" || mark == "X",
              line.character(index + 2) == "]" else { return nil }
        return index..<(index + 3)
    }

    // MARK: - What a line is made of

    private static func inline(_ line: Line, from start: Int, at base: Int, into runs: inout [TokenRun]) {
        var index = start
        while let character = line.character(index) {
            switch character {
            case "\\": index += 2
            case "`": index = code(line, from: index, at: base, into: &runs)
            case "*", "_": index = emphasis(line, from: index, at: base, into: &runs)
            case "!", "[": index = link(line, from: index, at: base, into: &runs)
            case "<": index = autolink(line, from: index, at: base, into: &runs)
            default: index += 1
            }
        }
    }

    private static func code(_ line: Line, from index: Int, at base: Int, into runs: inout [TokenRun]) -> Int {
        let ticks = line.runLength(of: "`", from: index)
        guard let close = line.closingRun(of: "`", length: ticks, after: index + ticks) else {
            return index + ticks
        }
        emit(.string, index..<(close + ticks), of: line, at: base, into: &runs)
        return close + ticks
    }

    private static func emphasis(_ line: Line, from index: Int, at base: Int, into runs: inout [TokenRun]) -> Int {
        let marker = line.chars[index]
        let length = min(line.runLength(of: marker, from: index), 2)
        // `_` never opens inside a word, or `snake_case_names` would read as emphasis; `*` may,
        // which is what CommonMark says and what a diff of prose actually contains.
        guard marker == "*" || !isWord(line.character(index - 1)) else { return index + length }
        guard let close = line.closingRun(of: marker, length: length, after: index + length),
              marker == "*" || !isWord(line.character(close + length)) else { return index + length }
        emit(.keyword, index..<(close + length), of: line, at: base, into: &runs)
        return close + length
    }

    private static func link(_ line: Line, from index: Int, at base: Int, into runs: inout [TokenRun]) -> Int {
        let bracket = line.character(index) == "!" ? index + 1 : index
        guard line.character(bracket) == "[",
              let close = line.firstIndex(of: "]", after: bracket) else { return index + 1 }
        emit(.dotAccess, index..<(close + 1), of: line, at: base, into: &runs)
        guard line.character(close + 1) == "(",
              let paren = line.firstIndex(of: ")", after: close + 1) else { return close + 1 }
        emit(.string, (close + 1)..<(paren + 1), of: line, at: base, into: &runs)
        return paren + 1
    }

    private static func autolink(_ line: Line, from index: Int, at base: Int, into runs: inout [TokenRun]) -> Int {
        guard let close = line.firstIndex(of: ">", after: index) else { return index + 1 }
        let inner = line.text((index + 1)..<close)
        guard inner.contains("://") || inner.contains("@"), !inner.contains(" ") else { return index + 1 }
        emit(.string, index..<(close + 1), of: line, at: base, into: &runs)
        return close + 1
    }

    // MARK: -

    private static func emit(
        _ kind: TokenKind,
        _ range: Range<Int>,
        of line: Line,
        at base: Int,
        into runs: inout [TokenRun]
    ) {
        guard range.lowerBound < range.upperBound else { return }
        runs.append(
            TokenRun(
                kind: kind,
                range: (base + line.offsets[range.lowerBound])..<(base + line.offsets[range.upperBound])
            )
        )
    }

    private static func isWord(_ character: Character?) -> Bool {
        character.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
    }
}

extension Character {
    /// `DataTokenizer` keeps its own copy of this for the reason stated there — the lexers share no
    /// code by design, so each stays readable on its own.
    fileprivate var isASCIIDigit: Bool { isASCII && ("0"..."9").contains(self) }
}

/// What differs *within* one pair of changed lines: two strings in, ranges out — no dependency, no
/// process, and no colour named, so every awkward pair is an ordinary unit test. The same seam
/// shape the tokenizer sits behind, for the same reason.
public enum IntralineDiff {
    /// The stretches of `removed` and of `added` that have no counterpart on the other side, each
    /// in its own string's **UTF-16 offsets**.
    ///
    /// Both lists are sorted, never overlap, never leave their string's range and only ever break
    /// on a grapheme boundary — the scan walks `Character`s and counts UTF-16 units as it goes.
    ///
    /// Empty on both sides for an equal pair, for a line longer than the app will compare, and for
    /// a pair that reads as a **rewrite**: a line replaced outright is already tinted end to end,
    /// and emphasising all of it would say the same thing twice.
    ///
    /// - Parameters:
    ///   - removed: The old side of the pair.
    ///   - added: The new side of the pair.
    /// - Returns: The differing ranges of each side.
    public static func ranges(removed: String, added: String) -> (removed: [Range<Int>], added: [Range<Int>]) {
        guard removed != added,
              removed.utf16.count <= maxLineUnits,
              added.utf16.count <= maxLineUnits
        else { return ([], []) }

        // The lead both sides share is no difference, and a whitespace run is one atom: left in,
        // a re-indent marks each line's whole lead rather than the spaces that came or went.
        let lead = sharedWhitespaceLead(of: removed, and: added)
        let old = tokens(of: removed[lead.removedStart...], from: lead.units)
        let new = tokens(of: added[lead.addedStart...], from: lead.units)
        var matchedOld = [Bool](repeating: false, count: old.count)
        var matchedNew = [Bool](repeating: false, count: new.count)

        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix].text == new[prefix].text {
            matchedOld[prefix] = true
            matchedNew[prefix] = true
            prefix += 1
        }
        var suffix = 0
        while suffix < old.count - prefix,
              suffix < new.count - prefix,
              old[old.count - 1 - suffix].text == new[new.count - 1 - suffix].text {
            matchedOld[old.count - 1 - suffix] = true
            matchedNew[new.count - 1 - suffix] = true
            suffix += 1
        }

        let oldMiddle = prefix..<(old.count - suffix)
        let newMiddle = prefix..<(new.count - suffix)
        // Past the cap the middle is reported as one difference rather than lexed apart, which is
        // the whole of the quadratic bound: the table never exceeds `maxMiddleTokens` squared.
        if oldMiddle.count <= maxMiddleTokens, newMiddle.count <= maxMiddleTokens {
            for (oldIndex, newIndex) in commonSubsequence(old[oldMiddle], new[newMiddle]) {
                matchedOld[oldIndex] = true
                matchedNew[newIndex] = true
            }
        }

        guard sharesEnoughToRefine(old, new, matchedOld) else { return ([], []) }
        return (spans(over: old, matchedOld), spans(over: new, matchedNew))
    }

    /// Past this a line is machine-written rather than read word by word, and the reviewer is not
    /// scanning it for a changed word. UTF-16 units, applied to each side.
    private static let maxLineUnits = 4_096

    /// The trimmed middles' token cap. Beyond it the whole middle is one difference, so the
    /// longest-common-subsequence table can never exceed this squared.
    private static let maxMiddleTokens = 256

    /// Below this share of **non-whitespace** material in common the pair reads as a rewrite.
    /// Whitespace is excluded because indentation is common to almost every pair of code lines
    /// and would let a rewrite pass as a small edit on its leading spaces alone.
    private static let minCommonRatio = 0.25

    /// Whether refining the pair says more than the line's own tint already does.
    private static func sharesEnoughToRefine(_ old: [Token], _ new: [Token], _ matchedOld: [Bool]) -> Bool {
        let total = max(printedWidth(of: old), printedWidth(of: new))
        // Whitespace on both sides and nothing else: the difference *is* the whitespace, which is
        // the case this whole feature exists to make visible.
        guard total > 0 else { return true }
        var common = 0
        for (token, isMatched) in zip(old, matchedOld) where isMatched && !token.isWhitespace {
            common += token.range.count
        }
        return Double(common) / Double(total) >= minCommonRatio
    }

    private static func printedWidth(of tokens: [Token]) -> Int {
        tokens.reduce(0) { $0 + ($1.isWhitespace ? 0 : $1.range.count) }
    }

    /// The unmatched tokens as UTF-16 ranges, with two runs separated only by matched whitespace
    /// joined into one: a word and the word after it read as a single change, rather than as two
    /// blocks with a one-space hole punched between them.
    private static func spans(over tokens: [Token], _ matched: [Bool]) -> [Range<Int>] {
        var runs: [Range<Int>] = []
        var start: Int?
        for index in tokens.indices {
            if matched[index] {
                if let open = start { runs.append(open..<index) }
                start = nil
            } else {
                start = start ?? index
            }
        }
        if let open = start { runs.append(open..<tokens.count) }

        var joined: [Range<Int>] = []
        for run in runs {
            if let previous = joined.last, tokens[previous.upperBound..<run.lowerBound].allSatisfy(\.isWhitespace) {
                joined[joined.count - 1] = previous.lowerBound..<run.upperBound
            } else {
                joined.append(run)
            }
        }
        return joined.map { tokens[$0.lowerBound].range.lowerBound..<tokens[$0.upperBound - 1].range.upperBound }
    }

    /// What pairing an atom is worth. Every whitespace atom is the same string, so a subsequence
    /// counting atoms is free to pair a vanished space with an appeared one and skip the word
    /// between them; a word outscores every space a capped middle can hold, forbidding that trade.
    private static func worth(of token: Token) -> Int {
        token.isWhitespace ? 1 : maxMiddleTokens + 1
    }

    /// The classic longest-common-subsequence table over tokens, scored by `worth` rather than by
    /// count, returning index pairs into the arrays the slices came from. Bounded by its caller,
    /// never by itself.
    private static func commonSubsequence(
        _ old: ArraySlice<Token>,
        _ new: ArraySlice<Token>
    ) -> [(old: Int, new: Int)] {
        guard !old.isEmpty, !new.isEmpty else { return [] }
        let rows = old.count
        let columns = new.count
        var scores = [Int](repeating: 0, count: (rows + 1) * (columns + 1))
        for row in stride(from: rows - 1, through: 0, by: -1) {
            for column in stride(from: columns - 1, through: 0, by: -1) {
                let here = row * (columns + 1) + column
                let token = old[old.startIndex + row]
                scores[here] = token.text == new[new.startIndex + column].text
                    ? scores[here + columns + 2] + worth(of: token)
                    : max(scores[here + columns + 1], scores[here + 1])
            }
        }
        var pairs: [(old: Int, new: Int)] = []
        var row = 0
        var column = 0
        while row < rows, column < columns {
            let here = row * (columns + 1) + column
            if old[old.startIndex + row].text == new[new.startIndex + column].text {
                pairs.append((old.startIndex + row, new.startIndex + column))
                row += 1
                column += 1
            } else if scores[here + columns + 1] >= scores[here + 1] {
                row += 1
            } else {
                column += 1
            }
        }
        return pairs
    }

    /// One comparison atom. Word-level rather than character-level, with every run
    /// of whitespace an atom of its own — which is what makes a changed indent a difference the
    /// same machinery finds.
    private struct Token {
        let range: Range<Int>
        let text: Substring
        let isWhitespace: Bool
    }

    private enum Shape {
        case word
        case whitespace
        case other

        init(_ character: Character) {
            if character.isLetter || character.isNumber || character == "_" {
                self = .word
            } else if character.isWhitespace {
                self = .whitespace
            } else {
                self = .other
            }
        }
    }

    /// The whitespace both lines open with, character for character. Identical characters weigh
    /// identical UTF-16 units, so one count serves both sides.
    private static func sharedWhitespaceLead(
        of removed: String,
        and added: String
    ) -> (removedStart: String.Index, addedStart: String.Index, units: Int) {
        var removedIndex = removed.startIndex
        var addedIndex = added.startIndex
        var units = 0
        while removedIndex < removed.endIndex, addedIndex < added.endIndex {
            let character = removed[removedIndex]
            guard character.isWhitespace, character == added[addedIndex] else { break }
            units += character.utf16.count
            removedIndex = removed.index(after: removedIndex)
            addedIndex = added.index(after: addedIndex)
        }
        return (removedIndex, addedIndex, units)
    }

    /// Walks `Character`s and carries the UTF-16 offset alongside, so a token can only ever start
    /// and end on a grapheme boundary. Punctuation is never run together: each mark is its own
    /// token, because `(` and `,` are where a call's arguments actually differ.
    private static func tokens(of text: Substring, from baseOffset: Int) -> [Token] {
        var tokens: [Token] = []
        var index = text.startIndex
        var offset = baseOffset
        while index < text.endIndex {
            let start = index
            let startOffset = offset
            let shape = Shape(text[index])
            repeat {
                offset += text[index].utf16.count
                index = text.index(after: index)
            } while shape != .other && index < text.endIndex && Shape(text[index]) == shape
            tokens.append(Token(
                range: startOffset..<offset,
                text: text[start..<index],
                isWhitespace: shape == .whitespace
            ))
        }
        return tokens
    }
}

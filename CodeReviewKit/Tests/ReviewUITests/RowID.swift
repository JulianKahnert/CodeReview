@testable import ReviewUI

/// Names a row of `path` the way `HunkContent` names it, from the short suffix the assertions
/// read: `h0` is a part, `h0l3` one of its lines, `h0r1` a later part of a divided hunk.
/// `DiffContentTests` pins the literal format itself.
func rowID(_ suffix: String, in path: String = "a.txt") -> String {
    let body = suffix.dropFirst()          // past the leading "h"
    if let split = body.firstIndex(where: { $0 == "l" || $0 == "r" }) {
        let hunk = Int(body[body.startIndex..<split]) ?? 0
        let kind = body[split]
        let value = Int(body[body.index(after: split)...]) ?? 0
        return kind == "l"
            ? HunkContent.Line.id(filename: path, hunkID: hunk, line: value)
            : HunkContent.id(filename: path, hunkID: hunk, run: value)
    }
    return HunkContent.id(filename: path, hunkID: Int(body) ?? 0, run: nil)
}

func rowIDs(_ suffixes: [String], in path: String = "a.txt") -> [String] {
    suffixes.map { rowID($0, in: path) }
}

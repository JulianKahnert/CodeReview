import SwiftUI

/// A key press as the keyboard sent it, before anything decided what it means. It is the
/// whole of what a view may say about a key: which motion or command it stands for is the
/// reducer's call (ADR-008).
public struct KeyInput: Hashable, Sendable {
    // A case is named after the key cap, and a cap is one letter: the length floor is about
    // names, and these are not names.
    // swiftlint:disable identifier_name

    /// Every key the review binds, named rather than carried as a character, so an action a
    /// test reads says `.j` instead of a scalar — and a key that is not in here is a key the
    /// review does not answer to.
    public enum Key: Hashable, Sendable, CaseIterable {
        case h
        case j
        case k
        case l
        case f
        case i
        case t
        case r
        case c
        case o
        case x
        case space
        case questionMark
        case slash
        case `return`
        case escape
        case upArrow
        case downArrow
        case leftArrow
        case rightArrow
    }
    // swiftlint:enable identifier_name

    /// The three modifiers that change what a key means. Shift, caps lock and the function
    /// and numeric-pad flags AppKit sets on the arrow keys are dropped here rather than
    /// tolerated row by row: they do not make a different key.
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let command = Modifiers(rawValue: 1 << 2)
    }

    public let key: Key
    public let modifiers: Modifiers

    public init(_ key: Key, _ modifiers: Modifiers = []) {
        self.key = key
        self.modifiers = modifiers
    }
}

extension KeyInput {
    /// What SwiftUI is asked to deliver — one set for one `onKeyPress`, so there is no chain
    /// whose undocumented order could decide which handler sees a press first.
    static let bound: Set<KeyEquivalent> = Set(Key.allCases.map(\.keyEquivalent))

    /// `nil` for a key the review never named, which `bound` already makes unreachable — the
    /// initialiser stays failable so no view has a reason to force anything.
    init?(_ press: KeyPress) {
        guard let key = Key(press.key) else { return nil }
        self.init(key, Modifiers(press.modifiers))
    }
}

extension KeyInput {
    /// The key as the hint surfaces print it, derived from the row rather than restated
    /// beside it: a cap and the binding it advertises cannot disagree (ADR-008).
    var cap: String {
        // Modifiers read left of the cap, in the order the menu bar prints them.
        var cap = ""
        if modifiers.contains(.control) {
            cap += "⌃"
        }
        if modifiers.contains(.option) {
            cap += "⌥"
        }
        if modifiers.contains(.command) {
            cap += "⌘"
        }
        return cap + key.cap
    }
}

extension KeyInput.Key {
    /// A glyph where the keyboard prints one and a lower-case letter otherwise — never the
    /// key's Swift name, which is an identifier and not something to show a reviewer.
    var cap: String {
        switch self {
        case .space: "space"
        case .questionMark: "?"
        case .slash: "/"
        case .return: "↩"
        case .escape: "esc"
        case .upArrow: "↑"
        case .downArrow: "↓"
        case .leftArrow: "←"
        case .rightArrow: "→"
        default: String(keyEquivalent.character)
        }
    }

    var keyEquivalent: KeyEquivalent {
        switch self {
        case .h: "h"
        case .j: "j"
        case .k: "k"
        case .l: "l"
        case .f: "f"
        case .i: "i"
        case .t: "t"
        case .r: "r"
        case .c: "c"
        case .o: "o"
        case .x: "x"
        case .space: .space
        case .questionMark: "?"
        case .slash: "/"
        case .return: .return
        case .escape: .escape
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .leftArrow: .leftArrow
        case .rightArrow: .rightArrow
        }
    }

    /// Case-folded, because a shifted cap is the same key: shift is not one of the modifiers
    /// that change what a key means.
    init?(_ equivalent: KeyEquivalent) {
        let character = equivalent.character
        guard let key = Self.byCharacter[character]
            ?? character.lowercased().first.flatMap({ Self.byCharacter[$0] })
        else { return nil }
        self = key
    }

    private static let byCharacter: [Character: Self] =
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.keyEquivalent.character, $0) })
}

extension KeyInput.Modifiers {
    init(_ modifiers: EventModifiers) {
        var meaningful: Self = []
        if modifiers.contains(.control) {
            meaningful.insert(.control)
        }
        if modifiers.contains(.option) {
            meaningful.insert(.option)
        }
        if modifiers.contains(.command) {
            meaningful.insert(.command)
        }
        self = meaningful
    }
}

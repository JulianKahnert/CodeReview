import SwiftUI

extension LaunchFeature {
    enum KeyDispatch: Equatable, Hashable, Sendable {
        case motion(ReviewMotion)
        /// The highlighted row's pull request in the browser — the review's own `o`, one ring out.
        case openOnGitHub
    }

    /// The chooser's keymap, the review's in miniature (ADR-008): one table read by the reducer
    /// when a press arrives and by the view when `onKeyPress` has to answer before any reducer
    /// has run.
    static let keymap: [KeyInput: KeyDispatch] = [
        KeyInput(.j): .motion(.next),
        KeyInput(.downArrow): .motion(.next),
        KeyInput(.k): .motion(.previous),
        KeyInput(.upArrow): .motion(.previous),
        KeyInput(.l): .motion(.descend),
        KeyInput(.rightArrow): .motion(.descend),
        KeyInput(.h): .motion(.ascend),
        KeyInput(.leftArrow): .motion(.ascend),
        KeyInput(.o): .openOnGitHub
    ]

    /// Only the keys the chooser binds, so `?`, `Space` and every letter it does not answer to
    /// keep the list's own behaviour.
    static let boundKeys: Set<KeyEquivalent> = Set(keymap.keys.map(\.key.keyEquivalent))
}

extension LaunchFeature.State {
    /// `nil` for a key the chooser does not answer to, and for every key while one of
    /// `LaunchOverlays`' cards is up — a card has the keyboard, and the list under it is inert.
    func dispatch(for key: KeyInput) -> LaunchFeature.KeyDispatch? {
        guard !hasCardUp else { return nil }
        return LaunchFeature.keymap[key]
    }

    func handles(_ key: KeyInput) -> Bool { dispatch(for: key) != nil }
}

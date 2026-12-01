/// What the reviewer asked for, named for the motion rather than for the key cap: more than
/// one key produces the same motion, and what a motion *means* depends on which pane has
/// focus. Which keys those are is `ReviewFeature.keymap`'s to say, and the reducer's alone —
/// a view that decided what `j` does would put the keymap where no `TestStore` can reach it,
/// and the hint bar would have to state it a second time to render it (ADR-008).
enum ReviewMotion: Equatable, Hashable, Sendable {
    /// `j`, `↓`
    case next
    /// `k`, `↑`
    case previous
    /// `l`, `→` — one layer inwards: file list → diff; in the diff it expands a collapsed
    /// file. Never into insert — that is `i` alone, a command (ADR-010).
    case descend
    /// `Esc`, `h`, `←` — one layer outwards, and exactly one (*The three modes*). From insert it
    /// is the commit, which is why `Esc` is the one key that stays live in a session (ADR-010).
    case ascend
}

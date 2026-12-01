/// Where the keyboard is, as one value: a row is the selection or it is not, and the pane it sits
/// in has the keyboard or it does not. Both panes' rows carry it and the theme turns it into the
/// cursor bar's colour and the row's tint, so no view compares an id to find out.
public enum SelectionState: Equatable, Sendable {
    case unselected
    /// The selection, in the pane that has the keyboard.
    case active
    /// The selection, in the pane that does not — lazygit keeps it visible, dimmed, so the reviewer
    /// sees where they will land.
    case inactive
}

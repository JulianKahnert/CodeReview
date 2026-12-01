/// The one line the terminal card hands over (*Open reviews from the terminal*).
///
/// The bundle id is a literal rather than read from `Bundle.main`: the test and preview hosts
/// answer differently, which would flake the card's snapshot.
public enum TerminalCommand {
    public static let alias = "alias codereview='open -b de.JulianKahnert.CodeReview'"
}

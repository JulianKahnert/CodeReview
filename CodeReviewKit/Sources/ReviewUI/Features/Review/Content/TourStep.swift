/// The guided tour's six steps, in the order `TipGroup(.ordered)` runs them. A step is a value
/// the state resolves and a view places a tip for; which steps are left is TipKit's.
///
/// `public`, like `FileContent`/`HunkContent`, whose `tourStep` fields carry this type through
/// their own `public init`s.
public enum TourStep: String, Equatable, Sendable, CaseIterable {
    case openRepository
    case welcome
    case fileMode
    case hunkMode
    case lineMode
    case pullRequestInfo
}

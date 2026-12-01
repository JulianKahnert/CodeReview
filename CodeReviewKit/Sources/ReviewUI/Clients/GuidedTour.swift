import Dependencies
import DependenciesMacros
import IssueReporting
import TipKit

/// The tour's one side effect: retiring a step in TipKit's datastore, and re-arming all five for
/// Settings ▸ General.
///
/// A client rather than a direct `Tip`/`TipGroup` call from the reducer, so a reducer test can
/// script and assert on it (`GuidedTourTests`) — the same reason `Pasteboard` is its own client.
@DependencyClient
public struct GuidedTour: Sendable {
    /// Retires one step, so `TipGroup(.ordered)` moves to the next.
    public var retire: @Sendable (TourStep) async -> Void
    /// Re-arms every step, for Settings ▸ General. The chooser's token tip is untouched — it has
    /// its own eligibility (#143), not this datastore's.
    public var rearm: @Sendable () async -> Void
}

extension GuidedTour: TestDependencyKey {
    /// `retire` is a no-op: a retire call reaches every focus- and mark-driven test in the suite,
    /// most of which have nothing to do with the tour — `Pasteboard.testValue`'s reasoning.
    /// `rearm` stays loud: only `SettingsFeature` ever reaches it, so a test that replays the tour
    /// still has to script it, the way `SettingsFeatureTests` does, at no cost to the rest.
    public static let testValue = Self(retire: { _ in }, rearm: unimplemented("GuidedTour.rearm"))

    #if DEBUG
    public static let previewValue = Self(retire: { _ in }, rearm: {})
    #endif
}

extension GuidedTour: DependencyKey {
    public static let liveValue = Self(
        retire: { step in
            let tip: any TourTip
            switch step {
            case .openRepository: tip = OpenRepositoryTip()
            case .welcome: tip = WelcomeTip()
            case .fileMode: tip = FileModeTip()
            case .hunkMode: tip = HunkModeTip()
            case .lineMode: tip = LineModeTip()
            case .pullRequestInfo: tip = PullRequestInfoTip()
            }
            tip.invalidate(reason: .actionPerformed)
        },
        rearm: {
            // Not `Tips.resetDatastore()`: that is process-wide and would re-arm the chooser's
            // token tip too, whose eligibility (#143) deliberately ties to a working credential.
            await OpenRepositoryTip().resetEligibility()
            await WelcomeTip().resetEligibility()
            await FileModeTip().resetEligibility()
            await HunkModeTip().resetEligibility()
            await LineModeTip().resetEligibility()
            await PullRequestInfoTip().resetEligibility()
        }
    )
}

extension DependencyValues {
    public var guidedTour: GuidedTour {
        get { self[GuidedTour.self] }
        set { self[GuidedTour.self] = newValue }
    }
}

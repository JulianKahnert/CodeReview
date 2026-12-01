#if DEBUG
import Foundation
import Models

/// The App Store set's fixtures: one made-up project, `pantry`, reviewed as a working tree and as
/// its pull request, written as patch text so they read like a real change rather than a test shape.
extension DemoRepository {
    static let storePullRequestURL = URL(string: "https://github.com/pantry-app/pantry/pull/128")
        ?? URL(filePath: "/demo/storePullRequest")

    static let storeWorkingTreeFiles = [schedulerFile, itemFile, schedulerTestsFile, readmeFile]

    static let storePullRequestFiles = [schedulerFile, itemFile, schedulerTestsFile]

    static let storePullRequestFacts = PullRequestFacts(
        title: "Remind two days before food expires",
        body: "Reminders go out two days ahead, at nine in the morning, and skip what is already used up.",
        author: "mara-k",
        baseBranch: "main",
        headBranch: "expiry-lead-time",
        state: .open,
        hasConflicts: false,
        signals: PullRequestFacts.Signals(reviewDecision: .approved, mergeState: .clean, checks: .passing),
        labels: [PullRequestFacts.Label(name: "notifications", color: "1d76db")]
    )

    static let storePullRequestThreads = [
        ReviewThread(
            id: "PRRT_hour",
            path: schedulerFile.path,
            anchor: .line(25, side: .new),
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_hour_1",
                    author: "jonas",
                    body: "Should nine o'clock follow the quiet hours from Settings? Early shifts are out of the door by then.",
                    createdAt: Date(timeIntervalSinceNow: -3 * 3_600)
                ),
                ReviewThread.Comment(
                    id: "PRRC_hour_2",
                    author: "mara-k",
                    body: "Good call. I'll read it from `NotificationPreferences` instead.",
                    createdAt: Date(timeIntervalSinceNow: -40 * 60),
                    isMine: true
                )
            ]
        ),
        ReviewThread(
            id: "PRRT_lead",
            path: schedulerFile.path,
            anchor: .line(15, side: .new),
            comments: [
                ReviewThread.Comment(
                    id: "PRRC_lead_1",
                    author: "jonas",
                    body: "Much clearer than the raw seconds.",
                    createdAt: Date(timeIntervalSinceNow: -2 * 3_600)
                )
            ]
        )
    ]

    // A blank context line is `\u{20}`: the bare space a patch has there is trailing whitespace.
    private static let schedulerFile = file("Sources/Pantry/Inventory/ExpiryScheduler.swift", .modified, """
        diff --git a/Sources/Pantry/Inventory/ExpiryScheduler.swift b/Sources/Pantry/Inventory/ExpiryScheduler.swift
        index 15f9d44..dd1201a 100644
        --- a/Sources/Pantry/Inventory/ExpiryScheduler.swift
        +++ b/Sources/Pantry/Inventory/ExpiryScheduler.swift
        @@ -12,14 +12,17 @@ struct ExpiryScheduler {
             }
        \u{20}
             func schedule(for item: Item) async throws {
        -        let reminder = item.expiresOn.addingTimeInterval(-86_400)
        -        guard reminder > .now else { return }
        +        guard let reminder = calendar.date(byAdding: .day, value: -2, to: item.expiresOn),
        +              reminder > .now else { return }
        \u{20}
                 let content = UNMutableNotificationContent()
        -        content.title = "\\(item.name) expires tomorrow"
        +        content.title = String(localized: "\\(item.name) expires soon")
        +        content.body = String(localized: "Use it up by \\(item.expiresOn.formatted(.dateTime.weekday(.wide))).")
                 content.sound = .default
        +        content.threadIdentifier = item.shelf.rawValue
        \u{20}
        -        let components = calendar.dateComponents([.year, .month, .day], from: reminder)
        +        var components = calendar.dateComponents([.year, .month, .day], from: reminder)
        +        components.hour = 9
                 let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
                 let request = UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: trigger)
                 try await center.add(request)
        @@ -31,7 +34,7 @@ struct ExpiryScheduler {
        \u{20}
             func reschedule(_ items: [Item]) async throws {
                 center.removeAllPendingNotificationRequests()
        -        for item in items {
        +        for item in items where !item.isFinished {
                     try await schedule(for: item)
                 }
             }
        """)

    private static let itemFile = file("Sources/Pantry/Inventory/Item.swift", .modified, """
        diff --git a/Sources/Pantry/Inventory/Item.swift b/Sources/Pantry/Inventory/Item.swift
        index e37e025..81a50df 100644
        --- a/Sources/Pantry/Inventory/Item.swift
        +++ b/Sources/Pantry/Inventory/Item.swift
        @@ -5,4 +5,11 @@ struct Item: Identifiable, Codable, Hashable {
             var name: String
             var quantity: Int
             var expiresOn: Date
        +    var shelf: Shelf = .cupboard
        +
        +    var isFinished: Bool { quantity == 0 }
        +}
        +
        +enum Shelf: String, Codable, CaseIterable {
        +    case cupboard, fridge, freezer
         }
        """)

    private static let schedulerTestsFile = file("Tests/PantryTests/ExpirySchedulerTests.swift", .added, """
        diff --git a/Tests/PantryTests/ExpirySchedulerTests.swift b/Tests/PantryTests/ExpirySchedulerTests.swift
        new file mode 100644
        index 0000000..69bd0cc
        --- /dev/null
        +++ b/Tests/PantryTests/ExpirySchedulerTests.swift
        @@ -0,0 +1,11 @@
        +import Testing
        +@testable import Pantry
        +
        +struct ExpirySchedulerTests {
        +    @Test func skipsFinishedItems() async throws {
        +        let center = RecordingCenter()
        +        let scheduler = ExpiryScheduler(center: center)
        +        try await scheduler.reschedule([.milk(quantity: 0), .bread(quantity: 1)])
        +        #expect(center.identifiers == [Item.bread(quantity: 1).id.uuidString])
        +    }
        +}
        """)

    private static let readmeFile = file("README.md", .modified, """
        diff --git a/README.md b/README.md
        index 9064861..20bac53 100644
        --- a/README.md
        +++ b/README.md
        @@ -1,3 +1,4 @@
         # Pantry
        \u{20}
        -Keeps track of what is in the cupboard, and what to buy next.
        +Keeps track of what is in the cupboard, the fridge and the freezer, and what to buy next.
        +Pantry reminds you two days before something expires.
        """)

    private static func file(_ path: String, _ change: FileChange, _ patch: String) -> ChangedFile {
        ChangedFile(path: path, change: change, diff: UnifiedDiff.combine(UnifiedDiff.parse(patch + "\n")))
    }
}
#endif

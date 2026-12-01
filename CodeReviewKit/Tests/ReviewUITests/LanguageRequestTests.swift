import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Models
import Testing

@testable import ReviewUI

/// The offer that hangs under the jump bar for a file no lexer claims, and the mail its button
/// composes. Asked once per extension, and the same over a working tree and a pull request —
/// colour comes from the file's name, and the name is the same in either.
@Suite("Language request", .tags(.languageRequest), .dependencies)
@MainActor
struct LanguageRequestTests {
    init() {
        resetMovesOnAfterMarking()
    }

    @Test("A file no lexer claims offers to ask for it")
    func anUnlexedFileOffers() {
        let state = reviewing([file("lib/client.rb", changing: ["puts 1"])])

        #expect(state.languageRequest?.fileExtension == ".rb")
    }

    @Test("A coloured file, a nameless extension and a binary offer nothing")
    func everythingElseIsSilent() {
        #expect(reviewing([file("Sources/App.swift", changing: ["let x = 1"])]).languageRequest == nil)
        #expect(reviewing([file("Makefile", changing: ["all:"])]).languageRequest == nil)

        let binary = ChangedFile(path: "Assets/logo.sketch", change: .modified, diff: .binary)
        #expect(reviewing([binary]).languageRequest == nil)
    }

    @Test("The button opens a mail asking for that extension, and the offer does not come back")
    func requestingOpensTheMail() async {
        let opened = LockIsolated<[URL]>([])
        let store = TestStore(initialState: reviewing([file("lib/client.rb", changing: ["puts 1"])])) {
            ReviewFeature()
        } withDependencies: {
            $0.webBrowser.open = { url in opened.withValue { $0.append(url) } }
        }

        await store.send(.languageRequested(".rb")) { state in
            state.$askedExtensions.withLock { $0 = [".rb"] }
        }

        #expect(
            opened.value == [
                URL(string: "mailto:support@kahnert.me?subject=CodeReview%20.rb%20file%20Support")
            ]
        )
        #expect(store.state.languageRequest == nil)
    }

    @Test("Dismissing settles that extension without composing anything")
    func dismissingSettlesIt() async {
        let store = TestStore(initialState: reviewing([file("lib/client.rb", changing: ["puts 1"])])) {
            ReviewFeature()
        }

        await store.send(.languageRequestDismissed(".rb")) { state in
            state.$askedExtensions.withLock { $0 = [".rb"] }
        }

        #expect(store.state.languageRequest == nil)
    }

    @Test("Another extension still asks")
    func anotherExtensionStillAsks() {
        var state = reviewing([file("lib/client.rb", changing: ["puts 1"]), file("app/main.kt", changing: ["fun a()"])])
        state.$askedExtensions.withLock { $0 = [".rb"] }

        state.selectFile("lib/client.rb")
        #expect(state.languageRequest == nil)

        state.selectFile("app/main.kt")
        #expect(state.languageRequest?.fileExtension == ".kt")
    }

    @Test("A pull request asks the same thing in the same words")
    func aPullRequestAsksTheSame() {
        let state = pullRequest(reviewing: [file("lib/client.rb", changing: ["puts 1"])])

        #expect(state.languageRequest == reviewing([file("lib/client.rb", changing: ["puts 1"])]).languageRequest)
    }
}

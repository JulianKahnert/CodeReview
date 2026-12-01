import Testing

@testable import Models

/// The one rule behind every place this app names a pull request: the title where the host answered
/// with one, the address where it did not, and the address never on both lines.
@Suite("Pull request naming")
struct PullRequestNamingTests {
    private let address = "octo/review #41"

    @Test("A title read from the host names the review, with the address under it")
    func aTitleNamesTheReview() {
        let naming = PullRequestNaming(title: "Widen the context around a change", address: address)

        #expect(naming.title == "Widen the context around a change")
        #expect(naming.subtitle == address)
        #expect(naming.isAwaitingTitle == false)
    }

    @Test("A title still on its way holds the naming line empty, with the address already under it")
    func anAwaitedTitleHoldsTheLine() {
        let naming = PullRequestNaming(title: nil, address: address, isAwaitingTitle: true)

        #expect(naming.title.isEmpty)
        #expect(naming.subtitle == address)
        #expect(naming.isAwaitingTitle)
    }

    @Test("A title that never arrives leaves the address naming the review, with nothing beneath")
    func noTitleLeavesTheAddressAlone() {
        let naming = PullRequestNaming(title: nil, address: address)

        #expect(naming.title == address)
        // `nil` rather than empty: there is no second line at all, which is not the same as a
        // blank one.
        #expect(naming.subtitle == nil)
        #expect(naming.isAwaitingTitle == false)
    }

    @Test("A title of nothing but whitespace is no title at all")
    func aBlankTitleIsNoTitle() {
        let arrived = PullRequestNaming(title: "  \n ", address: address)
        let onItsWay = PullRequestNaming(title: "", address: address, isAwaitingTitle: true)

        #expect(arrived.title == address)
        #expect(arrived.subtitle == nil)
        #expect(onItsWay.title.isEmpty)
        #expect(onItsWay.isAwaitingTitle)
    }

    @Test("An answered title is never awaiting one")
    func anAnswerEndsTheWait() {
        let naming = PullRequestNaming(title: "Colour the diff by syntax", address: address, isAwaitingTitle: true)

        #expect(naming.title == "Colour the diff by syntax")
        #expect(naming.isAwaitingTitle == false)
    }
}

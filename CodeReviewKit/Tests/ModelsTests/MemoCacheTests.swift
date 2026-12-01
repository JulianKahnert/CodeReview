import Testing

@testable import Models

/// The memo both caches are built on. `NSCache` has no count to assert on — by
/// design, since what it holds is the system's call — so what is pinned here is the only thing a
/// memo owes its callers: a key resolves once, and two keys never answer for each other. The
/// resolve counter is what makes a hit observable at all.
@Suite("Memo cache")
struct MemoCacheTests {
    @Test("A key is resolved once and answered from the memo after that")
    func aRepeatedKeyIsACacheHit() {
        let cache = MemoCache<String, Int>()
        var resolves = 0

        let first = cache.value(forKey: "a") { resolves += 1; return 1 }
        let second = cache.value(forKey: "a") { resolves += 1; return 1 }

        #expect(first == 1)
        #expect(second == 1)
        #expect(resolves == 1)
    }

    @Test("Two keys never answer for each other, however they hash")
    func distinctKeysStayDistinct() {
        let cache = MemoCache<String, Int>()

        #expect(cache.value(forKey: "a") { 1 } == 1)
        #expect(cache.value(forKey: "b") { 2 } == 2)
        // Re-read, so this is the stored value rather than the one just resolved.
        #expect(cache["a"] == 1)
        #expect(cache["b"] == 2)
    }

    @Test("A structured key round-trips through the box that makes it an NSCache key")
    func aStructuredKeyRoundTrips() {
        struct Key: Hashable, Sendable {
            let path: String
            let id: Int
        }
        let cache = MemoCache<Key, String>()

        cache[Key(path: "A.swift", id: 0)] = "first"
        cache[Key(path: "B.swift", id: 0)] = "second"

        // The box compares by `isEqual`, not by `Hashable`: a wrong `isEqual` would make these
        // two the same entry, or make neither findable again.
        #expect(cache[Key(path: "A.swift", id: 0)] == "first")
        #expect(cache[Key(path: "B.swift", id: 0)] == "second")
        #expect(cache[Key(path: "A.swift", id: 1)] == nil)
    }

    @Test("A stored value can be taken back out again")
    func removalAndClearing() {
        let cache = MemoCache<String, Int>()
        cache["a"] = 1
        cache["b"] = 2

        cache["a"] = nil
        #expect(cache["a"] == nil)
        #expect(cache["b"] == 2)

        cache.removeAll()
        #expect(cache["b"] == nil)
    }
}

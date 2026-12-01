import Foundation

/// A memo whose size is the system's business, not ours.
///
/// Both caches in this app hold a *pure function's* answers — token runs and intra-line emphasis
/// per hunk, blob text per object — so an entry can never be stale, only unused, and the only
/// question a cache like that has to answer is when to let go. `NSCache` answers it the way no
/// hand-picked number can: it evicts under real memory pressure, and it does so on the platform's
/// own signal rather than on a count we guessed. That is why neither cache carries a budget any
/// more — a run budget cleared the whole memo at a threshold nobody could feel, and a blob
/// capacity had already been raised once because a 619-file review outgrew it.
///
/// `NSCache` needs reference types on both sides, so the key and the value are boxed here rather
/// than at each call site. `@unchecked` because `NSCache` is thread-safe by contract but carries
/// no `Sendable` conformance for its generic parameters; both boxes are immutable, so nothing
/// crosses a thread that could change under it. An actor would have been the checked alternative
/// and is not available to us: `hunkContents` is a computed property, and a memo it has to
/// `await` is a memo it cannot use.
package final class MemoCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    /// `NSCache` keys are compared with `isEqual(_:)` and bucketed by `hash`, never by
    /// `Hashable` — an `NSObject` box is the whole of what it takes to use a Swift key.
    private final class BoxedKey: NSObject {
        let key: Key

        init(_ key: Key) {
            self.key = key
        }

        override var hash: Int { key.hashValue }

        override func isEqual(_ other: Any?) -> Bool {
            (other as? BoxedKey).map { $0.key == key } ?? false
        }
    }

    /// Values may be structs, and `NSCache` stores objects.
    private final class BoxedValue {
        let value: Value

        init(_ value: Value) {
            self.value = value
        }
    }

    private let cache = NSCache<BoxedKey, BoxedValue>()

    package init() {}

    package subscript(key: Key) -> Value? {
        get { cache.object(forKey: BoxedKey(key))?.value }
        set {
            guard let newValue else {
                cache.removeObject(forKey: BoxedKey(key))
                return
            }
            cache.setObject(BoxedValue(newValue), forKey: BoxedKey(key))
        }
    }

    /// The memo's answer, resolving it on a miss. Two callers racing the same key both resolve —
    /// the function is pure, so the second simply overwrites an equal value, and holding a lock
    /// across the resolve would serialise the very work this exists to make cheap.
    package func value(forKey key: Key, resolving resolve: () -> Value) -> Value {
        if let hit = self[key] { return hit }
        let resolved = resolve()
        self[key] = resolved
        return resolved
    }

    /// Only the tests need this; a session's memo is otherwise only ever added to.
    package func removeAll() {
        cache.removeAllObjects()
    }
}

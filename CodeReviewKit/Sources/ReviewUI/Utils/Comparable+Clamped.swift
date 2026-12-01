extension Comparable {
    /// Named so a clamp cannot silently become a wrap-around — same shape, other behaviour.
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

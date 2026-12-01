import Foundation

extension Calendar {
    /// Midnights crossed between the two, never negative.
    func calendarDays(from start: Date, to end: Date) -> Int {
        max(0, dateComponents([.day], from: startOfDay(for: start), to: startOfDay(for: end)).day ?? 0)
    }
}

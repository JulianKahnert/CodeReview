/// Validation that predates the aggregate: kept only so nothing outside this package that still
/// calls it breaks, until every caller moves to ``Order/add(_:)`` and ``Order/place()``, which
/// enforce the same two rules as invariants instead of as an after-the-fact report.
public enum OrderValidator {
    public static func validate(lineCount: Int, total: Money) -> [String] {
        var problems: [String] = []
        if lineCount == 0 {
            problems.append("An order needs at least one line.")
        }
        if total.minorUnits < 0 {
            problems.append("An order's total cannot be negative.")
        }
        return problems
    }
}

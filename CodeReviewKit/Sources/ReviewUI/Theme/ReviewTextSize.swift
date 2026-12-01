/// Settings ▸ Appearance ▸ Text size, held directly in `@Shared(.appStorage(...))`.
/// Public: `PreviewCase` (`PreviewSupport`) carries it as one of its public axes.
public enum ReviewTextSize: String, CaseIterable, Sendable {
    case small, standard, large, larger
}

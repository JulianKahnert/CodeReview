/// The live seam: two implementations behind one dependency key, chosen by what the review is
/// addressed by — a `.pullRequest` ref routes to `gitHub`, a `.workingTree` one to `local`. Policy
/// lives here rather than beside either adapter, so `Models` — which sees both cases but neither
/// implementation — is the one place the choice is made (ADR-005).
///
/// Routed per call rather than once at open, so nothing above the seam has to know there is a
/// choice — and a test that overrides `$0.reviewAdapter` replaces both halves at once, exactly as
/// it did when there was only one.
extension ReviewAdapter {
    public static func routed(local: Self, gitHub: Self) -> Self {
        Self(
            changedFiles: { review, context, range in
                try await implementation(for: review, local: local, gitHub: gitHub)
                    .changedFiles(review, context, range)
            },
            changes: { review, context, range in
                implementation(for: review, local: local, gitHub: gitHub).changes(review, context, range)
            },
            setViewed: { review, target, viewed in
                try await implementation(for: review, local: local, gitHub: gitHub)
                    .setViewed(review, target, viewed)
            },
            show: { review, file, line in
                try await implementation(for: review, local: local, gitHub: gitHub).show(review, file, line)
            },
            read: { review, file in
                try await implementation(for: review, local: local, gitHub: gitHub).read(review, file)
            },
            write: { review, contribution in
                try await implementation(for: review, local: local, gitHub: gitHub).write(review, contribution)
            },
            conclude: { review, verdict, message in
                try await implementation(for: review, local: local, gitHub: gitHub)
                    .conclude(review, verdict, message)
            }
        )
    }

    private static func implementation(for review: ReviewRef, local: Self, gitHub: Self) -> Self {
        review.isPullRequest ? gitHub : local
    }
}

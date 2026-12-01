import Models

/// What the verdict overlay renders, resolved here rather than in a view body.
extension SubmitReviewFeature.State {
    /// The choice under the cursor is `.active` because the overlay *is* what the keyboard is
    /// driving while it is there — unless the box has taken it, which is what `message` says.
    public var overlayContent: SubmitPromptContent {
        SubmitPromptContent(
            choices: review.availableVerdicts.map { verdict in
                SubmitPromptContent.Choice(
                    verdict: verdict,
                    selection: verdict == choice ? .active : .unselected
                )
            },
            message: SubmitPromptContent.Message(
                kind: review.isPullRequest ? .reviewComment : .commitMessage,
                text: message,
                isRequired: messageIsRequired,
                isWriting: isWritingComment
            ),
            failure: failure,
            isSubmitting: isSubmitting,
            openProposals: openProposals,
            openHints: openHints
        )
    }
}

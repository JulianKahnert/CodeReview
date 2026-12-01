import Models
#if DEBUG
extension ReviewAdapter {
    /// `DEBUG` only, and deliberately not registered as `liveValue`: it exists so a
    /// preview or a snapshot test can render a known-good state without a checkout,
    /// which keeps "does the UI look right" a separate question from "did git return
    /// what we expected".
    ///
    /// More than one state scripts an update: the sequence emits each in turn and then
    /// ends, so a `TestStore` drives a live update deterministically and without a file
    /// system. One state — every preview and every snapshot case — behaves as it always
    /// has: emit, then end.
    ///
    /// A wider context is answered from the fixtures too, so the widened diff is a state
    /// a preview can render (*Read around a change*).
    ///
    /// Edits touch no file system either: `edits` observes each `write(.text)`, and
    /// `applyEditFailure` scripts a `.text` refusal (*Edit while reviewing*). Marks work the same
    /// way — `marked` observes each one and `setViewedFailure` scripts the index refusing (*Mark
    /// what you have read*).
    ///
    /// `marks` is the other half: viewed arrives *in* the streamed state, so a case that wants a
    /// mid-review screen hands the fixture over already carrying it rather than writing into a
    /// store of the app's own (ADR-009).
    ///
    /// `annotations` observes each `write(.remark)`, and `reviews` each `conclude` — a fixture is
    /// a working tree, so this is the demo's approve too, not only a pull request's; a case that
    /// reaches `conclude` without scripting `reviews` is claiming a verdict it never asked to
    /// observe.
    ///
    /// `notice` is what only a remote host can answer with: a case that renders the banner scripts
    /// the admission its answer carries, exactly as a real truncated list would arrive with one
    /// (ADR-008).
    public static func demo(
        _ states: DemoRepository...,
        marks: DemoRepository.Marks = .none,
        notice: ChangeSet.Notice? = nil,
        edits: (@Sendable (FileEdit) -> Void)? = nil,
        applyEditFailure: ReviewError? = nil,
        marked: (@Sendable (MarkTarget, Bool) -> Void)? = nil,
        setViewedFailure: ReviewError? = nil,
        annotations: (@Sendable (Annotation) -> Void)? = nil,
        reviews: (@Sendable (ReviewVerdict, String) -> Void)? = nil
    ) -> Self {
        Self(
            // The range is ignored for the reason `.libGit2` ignores it: a fixture is one
            // working tree, and it has no "last review" to measure from either.
            changedFiles: { _, context, _ in
                ChangeSet(
                    files: states.first.map { marks.applied(to: $0.changedFiles(at: context)) } ?? [],
                    notice: notice,
                    threads: states.first?.reviewThreads ?? [],
                    pullRequest: states.first?.facts
                )
            },
            changes: { _, context, _ in
                AsyncStream { continuation in
                    for state in states {
                        continuation.yield(
                            .success(ChangeSet(
                                files: marks.applied(to: state.changedFiles(at: context)),
                                notice: notice,
                                threads: state.reviewThreads,
                                pullRequest: state.facts
                            ))
                        )
                    }
                    continuation.finish()
                }
            },
            setViewed: { _, target, viewed in
                if let setViewedFailure {
                    throw setViewedFailure
                }
                marked?(target, viewed)
            },
            show: { _, _, _ in },
            read: { _, path in
                guard let content = states.first?.content(for: path) else {
                    throw ReviewError.editRefused(path: path, reason: "no fixture text for \(path)")
                }
                return content
            },
            write: { _, contribution in
                switch contribution {
                case let .text(text):
                    if let applyEditFailure {
                        throw applyEditFailure
                    }
                    let edit = FileEdit(text)
                    edits?(edit)
                    return .written(inverse: edit.inverse)

                case let .remark(annotation):
                    annotations?(annotation)
                    return .posted
                }
            },
            conclude: { _, verdict, message in
                guard let reviews else {
                    // Every fixture is a working tree, and every kind of review can conclude
                    // now — a case that reaches this endpoint without scripting `reviews` is
                    // claiming a verdict it never asked to observe.
                    throw ReviewError.commandFailed(
                        command: "conclude",
                        status: -1,
                        message: "this fixture did not script a `reviews` observer"
                    )
                }
                reviews(verdict, message)
            }
        )
    }
}
#endif

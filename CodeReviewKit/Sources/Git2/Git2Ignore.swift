import CGit2

extension Git2Repository {
    /// Adds `.gitignore`-style rules to this open repository only — held in memory, never written,
    /// and gone with the object. They are consulted before the repository's own `.gitignore` files,
    /// so a `!pattern` there cannot re-include what they exclude.
    ///
    /// - Parameter rules: The text of an ignore file, one rule per line.
    /// - Throws: ``Git2Error`` when libgit2 cannot parse them.
    public func addIgnoreRules(_ rules: String) throws {
        try check(git_ignore_add_rule(pointer, rules))
    }
}

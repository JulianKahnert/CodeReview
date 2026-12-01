# ``ReviewUI``

A keyboard-driven macOS surface for reading a diff, judging it, and writing the finding down where
the fix has to happen.

## Overview

CodeReview is for reviewing a lot of code you did not write. The two places that work happens today
are both awkward: GitHub's pull-request view has no real keyboard navigation, and on your own Mac
there is no review surface at all — the findings end up in a terminal while the code lives in files.

So the job the app is built around is a narrow one. Walk an unfamiliar diff fast. Judge each change.
Write the finding down where the fix has to happen — as a review TODO in the file itself, or as a
comment on the pull request — without leaving the keyboard.

Two things can be reviewed with the same keys: the uncommitted changes in a repository on this Mac,
and a GitHub pull request. Where the two part company — the handful of keys only a pull request
binds, and what a host is allowed to withhold — is <doc:LocalRepositoriesAndPullRequests>.

## Topics

### Start here

- <doc:YourFirstReview>
- <doc:Installing>

### How to

- <doc:OpeningALocalRepository>
- <doc:OpeningFromTheTerminal>
- <doc:OpeningAPullRequest>
- <doc:ReopeningARecentReview>
- <doc:SettingUpAGitHubToken>
- <doc:WalkingTheChangedFiles>
- <doc:WalkingHunks>
- <doc:ReadingAroundAChange>
- <doc:MarkingWhatYouHaveRead>
- <doc:StagingLineByLine>
- <doc:CopyingCode>
- <doc:EditingWhileReviewing>
- <doc:CommentingOnAPullRequest>
- <doc:ReviewingWithClaudeCode>
- <doc:ReadingThePullRequestInfo>
- <doc:OpeningWhatYouAreReading>
- <doc:WorkingInSeveralWindows>
- <doc:KeepingTheReviewUpToDate>
- <doc:GettingInTouch>

### Reference

- <doc:Keymap>
- <doc:MenuBar>
- <doc:LaunchArguments>
- <doc:MarksAndProgress>
- <doc:LanguageSupport>

### Understanding CodeReview

- <doc:TheThreeModes>
- <doc:WhyFilesCompleteThemselves>
- <doc:HowMarksSurviveAnEdit>
- <doc:LocalRepositoriesAndPullRequests>
- <doc:WhatTheAppDeliberatelyCannotDo>

### Questions

- <doc:FAQ>

### API reference

- ``AppFeature``
- ``AppView``
- ``ChooserSelection``
- ``CommentContent``
- ``CommentsFeature``
- ``ComponentCase``
- ``ComponentCatalog``
- ``DiffContextSteps``
- ``DiffFeature``
- ``DiffPlaceholder``
- ``DiffReveal``
- ``DiffScroll``
- ``EditFailureContent``
- ``EditorFeature``
- ``FileContent``
- ``FileHeaderContent``
- ``FileTreeFeature``
- ``HunkContent``
- ``IntralineDiff``
- ``KeyInput``
- ``LaunchFeature``
- ``LineModeFeature``
- ``MarkingFeature``
- ``NoticeContent``
- ``Pasteboard``
- ``PreviewCase``
- ``PreviewCatalog``
- ``PreviewScreen``
- ``PullRequestInfoContent``
- ``PullRequestLaunch``
- ``RecentReviewContent``
- ``ReviewFeature``
- ``ReviewProgressContent``
- ``ReviewScene``
- ``ReviewView``
- ``SettingsView``
- ``SubmitPromptContent``
- ``SubmitReviewFeature``
- ``TokenPromptFeature``

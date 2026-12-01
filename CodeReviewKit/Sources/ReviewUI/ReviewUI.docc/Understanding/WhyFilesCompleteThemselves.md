# Why files complete themselves

What a ticked file claims, and why review coverage is only ever rounded down.

A file is not something you tick. It is what its parts add up to. Mark every hunk of a file and the
file is done — there is no separate step and nothing to confirm, because the file's state was never
stored separately from its hunks.

That is the whole design in one sentence: **coverage is never rounded up, always rounded down.** A
file ticked because two of its lines were read would over-report how much of the change has been
looked at, and that is the one failure this app cannot have.

## A local repository: the arithmetic is git's

A mark is a staged region, and the checkbox is a reading of what the index holds
(<doc:HowMarksSurviveAnEdit>). So completion is not a rule the app applies afterwards — a file reads
as viewed exactly when nothing of it is left unstaged.

That is also why partial credit is honest by construction. A hunk with two of its five lines staged
cannot claim more than two, because the claim is derived from the index rather than from what was
pressed.

## A pull request: the host only knows files

GitHub keeps one **Viewed** checkbox per file and nothing finer. Marks below that grain are the
session's own, at every size the review can address — a hunk, a run, one line: the file flips on the
host once its last change line is credited, and un-flips the moment any part of it is taken back.

The asymmetry is deliberate, and it is the same rule seen from both sides. Adding coverage has to be
earned whole. Removing it has to be believed at once — a reviewer who takes something back has found
a reason to, and the host should hear about it immediately.

Two things follow, and both are the price of that rule:

- A hunk or a line marked on a pull request is not visible to anyone else until the whole file is
  done.
- Quitting forgets that credit, because the only place that could have kept it was the session.

What survives is the part that means the same thing in both kinds of review: a ticked file has been
dealt with entirely. The mechanics per mode are in <doc:MarksAndProgress>, and marking itself in
<doc:MarkingWhatYouHaveRead>.

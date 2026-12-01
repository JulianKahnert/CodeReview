# Menu bar

What the app puts in the menu bar, where each item sits, and when it is greyed out.

## The items

| Menu | Item | Shortcut | Greyed out when |
|---|---|---|---|
| CodeReview | **Copy Terminal Command…** | none | no window is focused |
| CodeReview | **Settings…** | ⌘, | never |
| File | **New Window** | ⌘N | never — a second window, opening on the chooser |
| File | **Open Repository…** | ⌘O | no window is focused |
| File | **Open Pull Request…** | ⇧⌘O | no window is focused |
| File | **Choose Xcode Project…** | none | there is no review in front, or it is a pull request |
| View | **Refresh** | ⌘R | no window is focused |
| Edit | **Undo** | ⌘Z | nothing is being typed and there is no edit to take back |
| Edit | **Redo** | ⇧⌘Z | nothing is being typed |
| Help | **Keyboard Shortcuts** | none | there is no review, or an editor has the keyboard |

**Copy Terminal Command…** needs a window in front to grey against; Settings ▸ General ▸ Terminal
hands over the same line without needing one — see <doc:OpeningFromTheTerminal>.

Two placements are worth knowing, because neither is where a menu bar usually puts them:

- **Refresh** is in the **View** menu, above *Enter Full Screen* — not in File beside the two Open
  items.
- **New Window** sits *above* **Open Repository…** and **Open Pull Request…**, not below them.

**Keyboard Shortcuts** and **Choose Xcode Project…** are the items with no key equivalent. For the
first that is deliberate: `?` inside a review opens the same overlay, and a menu shortcut would take
that key away from the review — see <doc:Keymap>. The other is reached rarely enough that a key
equivalent would only take one from the review too.

**Settings…** opens the settings window, a sidebar of six sections — General, Navigation,
Appearance, Accounts, Git and Locations — see <doc:OpeningAPullRequest>, <doc:MarkingWhatYouHaveRead>,
<doc:GettingInTouch>, <doc:OpeningALocalRepository> for the global ignore file and — for the GitHub
token — <doc:SettingUpAGitHubToken>.

**Choose Xcode Project…** names the project or workspace `o` opens this repository's files in, for a
repository Xcode will not open on its own — see <doc:OpeningWhatYouAreReading>. It is grey over a
pull request, whose files are on GitHub rather than on this Mac.

## The menu acts on the window in front

One window is one review, so a menu item has to be told which review it means, and it takes the
frontmost one. Close every window and every item but **New Window** goes grey, until ⌘N opens one
again. See <doc:WorkingInSeveralWindows>.

## Undo is two-tiered

Which ⌘Z you get depends on whether something is being typed.

| While | ⌘Z | ⇧⌘Z |
|---|---|---|
| An editor or a comment composer holds the keyboard | that text view's own undo | its redo |
| The review holds the keyboard | takes back the last committed edit, one level | nothing — there is no redo after a commit |

Taking an edit back is a local repository's affair. On a pull request nothing is written to a file, so
the only ⌘Z there is a composer undoing what you just typed — see <doc:EditingWhileReviewing> and
<doc:CommentingOnAPullRequest>.

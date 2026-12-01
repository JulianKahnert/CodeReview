# Language support

Which files are coloured by their syntax, what is deliberately left plain, and what the marks inside
a line mean.

Colour comes from the file's name. It is the same in the diff and in the editor, in both appearances,
and the same over a local repository and over a pull request.

Inside an open editor the colour is the one the hunk opened with: a line typed mid-session keeps its
neighbours' colour until the session ends, so that ⌘Z always steps back over your typing rather than
over a colour. Switching appearance while an editor is open re-colours what is in it.

## What is coloured

| Language | Files |
|---|---|
| Swift | `.swift` |
| TypeScript | `.ts`, `.tsx`, `.mts`, `.cts` |
| JavaScript | `.js`, `.jsx`, `.mjs`, `.cjs` |
| JSON | `.json` |
| YAML | `.yml`, `.yaml` |
| Shell | `.sh`, `.bash`, `.zsh`, and `.zshrc`, `.bashrc`, `.profile` |
| Markdown | `.md`, `.markdown` |
| Everything else | plain text |

What takes a colour: keywords, strings, comments, numbers, capitalised names, a name with a `(`
after it, a leading-dot member, and everything the compiler reads first — `@attribute`, `#macro`,
`#if`. A member reached through an instance is left plain, as it is on GitHub.

Two of those colours are reused rather than invented: a **JSON or YAML key** takes the colour of a
type, because a key is what you scan a configuration file for, and a **shell expansion** — `$HOME`,
`${PREFIX:-…}`, `$(…)` — takes the colour of a member, because it is the one thing in a script that
refers to something instead of stating it. A double-quoted shell string is coloured in pieces around
the expansions inside it. A **template literal** and a **regex literal** both take the string
colour, and a **decorator** — `@LogCalls()` — takes the same colour as `@attribute`.

TypeScript and JavaScript are one lexer with two keyword sets: `type`, `interface`, `enum`,
`satisfies` and `keyof` are keywords in a TypeScript file and ordinary identifiers in a JavaScript
one, because `const type = 'x'` is common JavaScript and painting it as a keyword would be a
visible lie. A `.tsx` or `.jsx` file has no markup grammar of its own — a capitalised tag reads as
a type through the same heuristic as any other capitalised name, an attribute value reads as a
string, and an attribute name or a text node takes no colour of its own — though a capitalised word
inside a text node still reads as a type by that same heuristic.

Markdown reuses colours in the same way rather than asking for new ones: a **heading** — marker
included, and a setext underline with it — takes the colour of a type, for a key's reason;
**emphasis** takes the keyword colour, because a run of text carries no weight of its own to show
it with; a **link's text** takes the member colour, because it is the one thing in a document that
refers instead of stating, and its target reads as a string, as inline code and an autolink do. A
bullet, an ordered marker and a `[ ]` task box are the keyword colour as the construct they are; a
thematic break and a fence line take the same colour as a YAML `---`; a quoted line and an HTML
comment are grey end to end.

## What is not coloured

| Not coloured | Why it is left out |
|---|---|
| A fenced code block's body, a shell heredoc, a YAML block scalar | the terminator is named on the line that opened the region, which a hunk starting inside it cannot see |
| Every other language | plain, exactly as before there was any colouring |

One limitation is worth expecting: a hunk is a window into the middle of a file, so a hunk that
**begins inside a block comment, a multiline string or a template literal** is coloured as though
it began at the top level.

That limitation covers Swift, TypeScript and JavaScript. A hunk beginning right after a dangling
`*/` is still seeded correctly — the closer is unambiguous evidence — but a template literal has no
counterpart to that mitigation: a backtick opens and closes with the same character, so a hunk
opening inside one is mis-coloured with no pre-scan to help it. The row in the table above aside,
nothing in JSON, YAML, shell or Markdown outlives the line it starts on, so a hunk of one of those
is coloured correctly wherever in the file it begins.

## Asking for a language

Open a file whose extension none of the tables above claims, and a band appears under the jump bar
saying so. **Request Support…** composes a mail to the app's author with that extension in the
subject; **Not Now** takes the band away. Either answer settles that extension for good — the band
never comes back for it, on any review, and the next unclaimed extension asks once of its own.

The band waits its turn: nothing appears over the shortcuts, the pull request's card, the verdict or
an open editor. It is the same over a local repository and over a pull request, since colour comes from
the file's name and the name is the same in either. Files with no extension — `Makefile`, `LICENSE`,
`.gitignore` — and binaries are never asked about.

## What changed inside a line

A removal tinted red end to end and an addition tinted green end to end say only *that* the line
changed. The parts that actually differ carry a stronger fill of the line's own colour, so a
changed indent, a tab that became spaces or a trailing space is something to look at rather than two
rows that read alike.

What is compared is **word atoms** — identifier runs, whitespace runs, single punctuation marks —
so a mark never cuts a word in half. Three rules keep it meaning one thing:

- **A line with no counterpart carries no mark.** Three removals against one addition pair the first
  of each; the other two are whole-line changes and are already tinted as such.
- **A line replaced outright carries no mark.** With less than a quarter of its material in common,
  the pair reads as a rewrite, and marking all of it would repeat what the tint says. Whitespace is
  left out of that measure, so shared indentation cannot make a rewrite look like a small edit.
- **The mark is a background; syntax colour is a foreground.** They never negotiate, so a changed
  keyword keeps its own colour on the fill.

A very long line — past about four thousand characters — is not compared at all, and reads as a
whole-line change.

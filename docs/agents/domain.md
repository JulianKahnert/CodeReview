# Domain Docs

How the engineering skills should consume this repo's domain documentation when exploring the codebase.

## Before exploring, read these

- **`GLOSSARY.md`** at the repo root. It does not exist yet; proceed silently without it. `/domain-modeling` creates it when a term actually gets resolved.
- **The ADRs**: they live in the maintainer's private notes rather than in this repo (decided 2026-10-18), indexed by a hub page there under "ADRs"; read the ones that cover the area you are about to work in. If the notes are not on this machine, as in a cloud session, CI or a fork, proceed silently and don't write ADRs anywhere else.

There is no `docs/adr/` in this repo and none is to be created.

## File structure

```
/
├── GLOSSARY.md                                  ← created when first needed
├── docs/agents/                                 ← this configuration
└── CodeReviewKit/Sources/ReviewUI/ReviewUI.docc ← the manual

the maintainer's private notes (not in this repo)
├── CodeReview hub                               ← indexes every ADR
└── adr/
    ├── adr-001--adr-nur-fuer-tragende-entscheidungen.md
    └── …
```

## Writing an ADR follows this repo's rules, not the skill's defaults

`CLAUDE.md` ("The manual is kept current"), ADR-001 and the private notes' own conventions are the authority, and they differ from what `/domain-modeling` assumes:

- A decision earns a new ADR only when it clears all four gates ADR-001 states: hard to reverse, surprising without context, a real trade-off, and binding on code the change does not touch. Most changes clear none.
- An ADR is German, named `adr-NNN--<kurze-behauptung>.md` with the next free number, frontmatter `type: explanation` and `tags: [adr]`. The sections are a TL;DR callout, then Kontext, Entscheidung, Folgen, Verworfene Alternativen, Verwandt. Add it to the hub's ADR index in the same change.
- An ADR whose answer changes is **edited**, not superseded by a new number: today's answer first, the earlier one moved into `## Verworfene Alternativen` as one line.

## Use the glossary's vocabulary

When your output names a domain concept (in an issue title, a refactor proposal, a hypothesis, a test name), use the term as defined in `GLOSSARY.md`. Don't drift to synonyms the glossary explicitly avoids.

If the concept you need isn't in the glossary yet, that's a signal: either you're inventing language the project doesn't use (reconsider) or there's a real gap (note it for `/domain-modeling`).

## Specs are not ADRs

A spec says what one feature builds and is finished when its tickets close; an ADR says why the code is the way it is and stays true until it is edited. A spec yields an ADR only for a decision that is hard to reverse and binds code beyond the feature; most yield none. Specs live in the maintainer's private notes (see `docs/agents/issue-tracker.md`).

## Flag ADR conflicts

If your output contradicts an existing ADR, surface it explicitly rather than silently overriding:

> _Contradicts ADR-007 (libgit2), but worth reopening because…_

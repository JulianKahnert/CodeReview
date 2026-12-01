# Copy code out of the diff

Taking a stretch of a hunk's code with you — into a terminal, a message, another editor.

## Steps

1. Point at the first line you want and drag down to the last.
2. Press ⌘C, or choose Edit ▸ Copy.

What lands on the clipboard is the code alone. The line numbers, the comment bubbles and the
cursor bar are not part of it, so the text pastes as source rather than as a screenshot of a diff.

Making the selection is pointer-only today: there is no review key that starts or grows it, so a
keyboard-only path is not available yet.

## A selection stays inside one hunk

Each hunk's lines are one piece of text, so a drag stops at the hunk it started in. To take code
from two hunks, copy each of them.

A hunk of several thousand lines is the one exception: it is drawn in a few pieces, and a drag
stops at a piece there. Dragging again from where it stopped takes the rest.

A removed line and the line that replaced it are both in the selection where the drag crosses
them, exactly as they are on screen.

## Long lines

Lines are never wrapped. A line wider than the pane scrolls sideways, and the line numbers and the
comment bubbles stay where they are while the code travels under them.

## On a pull request

Identical. The diff is the host's, and the selection and ⌘C behave the same way.

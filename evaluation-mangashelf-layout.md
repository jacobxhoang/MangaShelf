# MangaShelf layout

## Anti-Pattern Verdict
Minor Issues — no manipulative patterns found. One dead-end state was found and fixed.

## Priority Issues

### Major

**The library shows two covers across an iPhone**
- **What happens:** The cover grid asked for a 112-point minimum cell, which fits two columns on a 390-point screen, so only about four titles are visible without scrolling.
- **Why it matters:** People scanning a library see half as many titles per screen and scroll twice as far.
- **Breaks:** layout density for a scan-and-pick task.
- **Change:** The grid now asks for a 100-point minimum cell, which fits three columns; one shared grid component is used by the library and every source.

### Minor

**A long summary pushes the chapter list below the fold**
- **What happens:** The summary printed in full above the chapter list; a long one moves the first chapter out of view.
- **Why it matters:** Reading a chapter is the task on this screen; a secondary block delays it.
- **Breaks:** hierarchy follows product priority, not content order.
- **Change:** The summary shows three lines with a More/Less control for longer text; shorter summaries are shown whole with no control.

**The reader's top-bar buttons are 32 points across**
- **What happens:** The back button and the mode menu each have a 32-point hit area.
- **Why it matters:** A target under 44 points is harder to hit one-handed and for people with motor impairments.
- **Breaks:** touch target size.
- **Change:** Both buttons now have a 44-point hit area with a rectangular content shape.

### Cosmetic

**The chapter list draws a separator after its last row**
- **What happens:** Every chapter row is followed by a divider, including the last, which reads as a trailing line into empty space.
- **Why it matters:** Noise at the end of the list.
- **Breaks:** rhythm.
- **Change:** The divider is drawn only between rows.

**Spacing values are one-offs**
- **What happens:** Screens use 6, 10, 14, 16 and 18 points with no shared scale; the reader's top and bottom bars use different horizontal insets.
- **Why it matters:** Tight and generous intervals stop reading as a rhythm.
- **Breaks:** documented spacing scale.
- **Change:** A spacing scale (6 / 8 / 12 / 16 / 24) is in `Layout.swift` and the screens compose from it.

## Positive Findings

- The empty library is a proper empty state with a way out (Browse sources), not a blank grid.
- Errors on the chapter list name the fault and offer a retry instead of showing an empty list.
- Search is present on the library and on every source, with its prompt naming what it searches.
- The reader's chrome carries the current mode, and its page slider is labelled with both endpoints.
- Destructive actions (remove from library, clear progress) are reversible or confirmed.

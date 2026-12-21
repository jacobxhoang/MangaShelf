## Accessibility Audit — Per WCAG Principle

### Perceivable

**High — cover images are announced as unnamed images beside the same title text**
- **Fails:** non-text content (WCAG 1.1.1).
- **Change:** `MangaCover` is marked decorative (`accessibilityHidden(true)`); the title beside it carries the name, and its label is the title.
- **Test:** With VoiceOver on, a grid cell reads "One Piece, heading, button" once — no "image" announcement before the title.

### Operable

**Medium — the reader's two top-bar buttons have 32-point hit areas**
- **Fails:** target size (minimum) at 24×24 (WCAG 2.5.8) is met, and falls short of the recommended 44×44 for primary controls.
- **Change:** the back button and the mode menu are 44×44 points with a rectangular content shape.
- **Test:** In the reader, each control can be tapped one-handed without hitting its neighbour; with a pointer assistive device both activate without precision.

**Keep — the reader's page turn and chrome tap has a single-pointer alternative**
- **Value:** edge taps turn pages, tap the centre toggles the chrome; no gesture-only action.
- **Keep — the reader's double-page toggle and zoom have a non-gesture path**
- **Value:** the mode menu toggles double page, double tap toggles fit and 2×; pinch is not the only way to zoom.

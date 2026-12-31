# NOCA Mac design

A voice assistant for one person on their own Mac. The job of the main window: say what you want, see what NOCA did, stop it.

## Rules (from sebre-design)
- System font, SF Symbols, system light and dark. One accent (`accent` in `App.swift`), used for the primary action and selection only.
- No gradients, no icon in a tile, no card around every row, no long dashes, no explainer line under every control.
- Keep lines that protect the user: what leaves the Mac, what runs without asking.
- Every screen has loading, empty, error and success states.

## Quick bar, 2026-12-31
⌃⌥Space shows a floating bar (material, one field, the last reply, Esc closes). Home lists five things to try in one grouped list. Replies show how long they took. Screens are rendered by CI into `docs/screens`.

## Retouch, 2026-12-25
Done: flat surfaces, replies as plain text, shorter copy, empty states for Files, Browser and Activity, question cards as a list.
Still to check on the running app: sidebar, toolbar, large text.

# NOCA Mac design

A voice assistant for one person on their own Mac. The job of the main window: say what you want, see what NOCA did, stop it.

## Rules (from sebre-design)
- System font, SF Symbols, system light and dark. One accent (`accent` in `App.swift`), used for the primary action and selection only.
- No gradients, no icon in a tile, no card around every row, no long dashes, no explainer line under every control.
- Keep lines that protect the user: what leaves the Mac, what runs without asking.
- Every screen has loading, empty, error and success states.

## Retouch plan, one layer per step
1. Surfaces: flat welcome icon or none, flat composer (no material), replies as text with only the user's message filled.
2. Copy: cut helper captions in settings, onboarding and the tour; shorten the welcome walkthrough.
3. Screens: give Browser, Files, Commands and Activity real empty and error states.
4. Proof: screenshots of the real app in light, dark and large text.

# Plan: a click-through agent for NOCA Mac

Goal: "turn the volume up", "close all my windows", "click the search box in Safari and type cats", "make a new folder called Taxes" actually happen on the Mac, the way a computer-use assistant does, on an 8 GB M3 with a 1.7B model.

## What exists today

| Piece | Where | State |
|---|---|---|
| Open app, read windows, cursor, display | `Apps.swift`, `assistant.py` | works |
| Press a named button in the frontmost app | `Apps.swift` `click app control` | works, exact label only, one step |
| Safari control (tabs, click link, fill search) | `Safari.swift` | works, needs Safari JS permission |
| Click/fill a named control in the built-in browser | `Router.swift` `control` | works, exact label |
| Accessibility tree, click/press/set text/select/focus actions | NOCA `controllers/computer_controller/platforms/macos/semantic.py` | exists upstream, not wired in |
| Screen and window capture | NOCA `platforms/macos/visual.py` | exists upstream, not wired in |
| Auto mode (no approval prompts), Stop/Pause, Activity log | app | works |

Missing: a loop that looks at the screen, picks the next control, acts, and checks the result.

## Design rule for a 1.7B model

Do not ask the model to reason or to produce coordinates. Make every model call a **multiple-choice question with a one-token answer** over a short numbered list. The router already proves this works (34/36 after tuning). Everything else is deterministic code.

## The loop (Observe, Choose, Act, Verify)

1. **Observe.** Read the Accessibility tree of the frontmost app: role, label, value, enabled, available actions. Keep the 30 to 40 most relevant elements, ranked by word overlap with the goal (the browser link chooser already does this). If the tree is empty (Electron, games, canvases), screenshot the window and run Apple Vision text recognition (`VNRecognizeTextRequest`, built in, no extra RAM) to get labelled boxes with coordinates.
2. **Choose.** Prompt: goal, step so far, numbered list. Answer: one number, or `done`, or `stuck`. Decode only digits and those words (logit mask) so a bad answer is impossible.
3. **Act.** Prefer the semantic action (press, set value, select, focus). Fall back to a synthetic click at the element centre, and keystrokes last. Auto mode skips the prompt. Hard blocks stay: buy/pay/send/delete labels, password and card fields.
4. **Verify.** Observe again. Success only if the tree changed in the expected way (new window, value equals typed text, control state flipped). No change twice in a row means stuck: stop and say so. Step budget 12, repeated-state detection, Stop button and Escape always win.

## Three layers, cheapest first

Most everyday requests need no model loop at all.

1. **Skills (deterministic, no model).** A fixed library the router can pick: volume up/down/mute/set, brightness, dark mode, Do Not Disturb, Wi-Fi/Bluetooth toggle, screenshot (`screencapture`), lock screen, close/minimise/hide all windows or one app, quit app, switch app, new Finder folder, empty-state clean ups, open URL/file in a named app. Implemented with AppleScript, `osascript`, `shortcuts run`, or Accessibility. Add a router label per skill and retrain.
2. **Menu bar commands.** Every app's menu bar is a complete, searchable list of its commands (`File ▸ New Window`, `Format ▸ Bold`). Flatten it to "File > New Window" strings, rank against the request, pick with the 1-token chooser, press with `AXPress`. This single trick covers a large share of "do X in app Y" requests and is the highest-leverage step after skills.
3. **General loop above** for everything left, with typing via set-value first and keystrokes second.

## Where the tuning goes

- Extend `train/make_data.py` with a second dataset: (goal, numbered element list) to index. Generate lists from real trees of stock apps (Notes, TextEdit, Finder, Calculator, System Settings, Safari) with the correct index known, plus distractors. Train a second LoRA on the same base; load only for the chooser call, same scale trick as `assistant.lora()`. Hold out apps the data never saw.
- Keep one model resident. No vision model (too large for 8 GB). Optional: the user can point the chooser at Qwen3-4B through the new model setting if they have headroom.

## Safety

- Visible "NOCA is controlling your Mac" indicator, Escape and the existing Stop button always abort.
- Per-step log in Activity (what was pressed, in which app, before/after state).
- Normal mode asks once per plan, listing the steps; Auto mode runs straight through (already warned).
- Never type into secure fields, never press labels on the deny list, never act on an app other than the one the plan names without re-planning.
- macOS permissions still apply: Accessibility and Screen Recording. Add both to the first-run walkthrough (currently Accessibility and Calendars are missing there).

## Build order

| Step | What | Done when | Estimate |
|---|---|---|---|
| 1 | Skills library and router labels | volume, mute, close all windows, screenshot, dark mode work from typed requests | 1 day |
| 2 | Menu bar flatten and chooser | "new window in Safari", "bold" in TextEdit work | 1 to 2 days |
| 3 | Observe/Choose/Act/Verify loop on AX trees | "type hello in a new TextEdit doc", "click Reload in Safari" | 2 to 3 days |
| 4 | Vision OCR fallback | works in an Electron app | 1 day |
| 5 | Chooser LoRA and data | chooser accuracy over the base model on held-out apps | 1 to 2 days |
| 6 | Safety UI, walkthrough permissions | indicator, Escape, log, permissions pages | 1 day |
| 7 | Benchmark | 40 tasks across 6 stock apps, success within 12 steps; ship only at 80% or better on tasks not used for tuning | 1 to 2 days |

## Honest ceiling

A 1.7B local model will not match a large hosted vision model on open-ended, unfamiliar apps. The realistic target is reliable control of the common 80%: system settings, window management, menu commands, and forms in well-labelled apps. Anything unclear should stop and say so instead of guessing.

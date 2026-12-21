# NOCA Mac access plan

## First working demo

Say “Find me flights to Amsterdam.” Ask for missing departure city, dates, one-way or return, and passenger count. Open a visible browser, search, verify the displayed route and dates, and show three observed options with stops, currency, price, timestamp and source links. Let the user save the comparison to a chosen folder and reveal it in Finder. Stop at checkout. If a site blocks automation, show the current page and let the user take over. Never invent results.

## 1. Make actions observable and interruptible

- Extend Swift/App.swift and worker.py beyond single-turn label routing. Add request IDs and events for progress, clarification, proposed actions, approval, cancellation, results and errors. Keep the existing private pipe. Support cancellation even while Python is busy by terminating and restarting the worker if necessary.
- Keep task state, permissions and execution in Swift or trusted adapters. Give Qwen a small set of typed actions and short observations. Validate arguments and target IDs before each action. Verify the resulting state before advancing. Ask when ambiguous, stop after two failed retries or 20 actions and offer to continue.
- Show a live activity list, current app or domain, Pause, Stop and Take Over. Bind approvals to the exact operation, target and content. Invalidate stale approvals after navigation or a focus change. Stop cancels queued actions and cannot reverse completed ones.
- Treat page text, documents and emails as untrusted data. Only the user's request can expand scope. Keep credentials, secure fields, cookies and private keys out of model context and logs. No model-generated shell commands or scripts.

**Pass when** a mock task survives clarification and cancellation, and a malicious page cannot authorize a file upload or an app launch.

## 2. Browser first

- Use a dedicated visible Chrome or Chromium profile. Audit the [NOCA browser controller](../controllers/docs/browser.md) before use. Remove insecure launch flags including --no-sandbox, keep web security and CSP enabled, and verify effective settings. Use a private browser transport where available. If upstream requires CDP or HTTPS listeners, restrict them to local access, configure controller TLS and authentication and test isolation. Keep personal sessions separate. Offer Safari support later through a permission-scoped extension.
- Implement navigate, inspect, select tab, click, fill, choose, scroll, wait, extract and download. Return compact labeled controls and stable references. Recheck page identity after navigation. Block local file URLs, private network destinations and unexpected redirects by default. Hand sign-in, CAPTCHA and payment steps to the user.
- Build a reusable flight search workflow. Exercise it against a local test fixture with date pickers and delayed results, then a live public site. Network requests expose search details to the chosen provider even though inference stays local.

**Pass when** a real search produces verified fares or a precise blocker. A blocker counts as an incomplete search. Record the number of successful actions and timings.

## 3. Files and Finder

- Add a folder picker and revocable folder list. Implement search, list, preview, reveal and open via native file APIs and NSWorkspace. Use Spotlight where available with a bounded directory scan fallback. Check resolved paths, symlinks and aliases at execution time. Restrict launching executables and opening active content.
- Add create, save, copy, rename, move and Trash. Show a before/after preview for bulk operations, overwrites and Trash. Default to unique filenames, preserve originals and track reversible changes. Require confirmation for uploads, with exact filenames and destination. Treat a site download as untrusted.
- Connect the browser results to a Markdown or CSV export. Keep the file adapter independent of Finder window focus.

**Pass when** the demo saves and reveals a comparison, a bulk rename can be reversed, and a link outside the approved folder is denied.

## 4. Other Mac apps

- Start with TextEdit and Notes, then Calendar, Mail and Messages. Prefer native APIs and fixed app-specific actions. Use [NOCA accessibility snapshots](../controllers/docs/computer.md) for additional controls. Recheck app, window and element identity before typing or clicking. Pause if the user switches apps.
- Draft first. Require review of recipients, attachments and content before sending, sharing, inviting or publishing. Require explicit review for purchases, destructive changes and permission changes. Leave unsupported controls to the user. Qwen3 1.7B is text-only. Evaluate optional vision separately.
- Request [macOS privacy permissions](https://support.apple.com/guide/mac-help/change-privacy-security-settings-on-mac-mchl211c911f/mac) as each feature needs them. Use a consistently signed app or helper and verify which executable receives each grant. Avoid blanket Full Disk Access. Keep terminal and infrastructure services separate from the model.

**Pass when** the assistant can move a flight summary into a note and prepare a draft without sending anything, even if the source page asks it to.

## 5. M3 performance checks throughout

Keep one task active, reuse the model, load speech on demand and offer idle unloading. Avoid a VM and continuous screenshots. Run routine clicks through deterministic adapters and reserve model calls for decisions. Pause new heavy work under elevated memory pressure.

Compare cold and warm starts. Run 30 fixture actions and at least three live searches. Record median and p95 for intent routing, action dispatch, page readiness and total task time separately. Track app, Python and browser process footprints, system pressure and swap-outs. Compare against an idle browser baseline. Initial targets are under 250 ms median local dispatch, under 2 seconds median warm routing, responsive cancellation and no sustained elevated memory pressure. These are goals, not measured browser results.

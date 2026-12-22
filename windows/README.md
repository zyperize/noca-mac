# NOCA for Windows

A local assistant for Windows 10/11 x64. No GPU, no account, no API key. A port of the Mac app in this repository.

## Install

Needs Python 3.12 (`winget install Python.Python.3.12`), about 3.5 GB of disk and 8 GB of RAM.

```powershell
git clone https://github.com/zyperize/noca-mac.git
cd noca-mac
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

Then open **NOCA** from the Start menu. Keep the cloned folder: the app runs from it. Downloads are pinned and checksum-checked: llama.cpp b13604, `ggml-org/Qwen3-1.7B-GGUF` (Q4_K_M, 1.3 GB) and the Python packages in `requirements.lock`.

## Why this stack

- **Python**: the Mac app's `planner.py` and `worker.py` run unchanged.
- **llama.cpp**: a prebuilt CPU server, so nothing to compile. It can stop at one layer, which the router needs.
- **Tk** (in Python): a chat window with no browser engine. Sites open in your own browser, so no web page ever runs inside the assistant.

## What it does

- Chat, web search, opening sites, summarising a page.
- Open, switch to, minimise and close apps; volume; screenshot; dark mode; lock.
- Search, read, create, copy, move, rename and recycle files, only in folders you add.
- Note and document drafts (a text file in `Documents\NOCA`), email drafts (your mail app).

File commands: `search for files…`, `read file <path>`, `create | path | text`, `move | from | to`, `recycle | path`.

## Safety

- It never pays, buys, sends, deletes, orders or fills in a form. Recycle Bin only.
- It asks before closing apps, locking, changing files, and before searches it inferred. File reads requested over the API ask too.
- It creates only plain text types. It moves, renames or copies only single documents and media files, never folders, programs, scripts or shortcuts.
- Files: no network or device paths, links, junctions, `AppData`, `Startup`, system folders or dot-folders.
- Web: public `http`/`https` only; local addresses and passwords in addresses are refused.
- Local API is off at every start. When on: `127.0.0.1` only, random token, Host checked, browser origins refused.

With the API on: `python windows\noca\cli.py "open youtube"`, or `--mcp` for an MCP server (use the Python in `%LOCALAPPDATA%\NOCA\venv`).

## Not ported

- Voice dictation (use `Win+H`) and spoken replies.
- Pressing buttons or typing in other apps; clicking or filling web pages.
- Text messages, calendar, browser tabs, reading the page open in your browser.
- Built-in browser, flight comparison, multi-step "and then" chains, Auto mode, organise-folder, undo.
- Global hotkey, performance panel, tutorial, choosing another model.
- Page summaries fetch the address again without your sign-ins; pages that need JavaScript may give no text.
- System proxies are ignored.
- File checks run before the action, so another program swapping a folder for a junction in that instant is not caught.

## Check it on a real PC

Automated tests run on a Windows server. They do not prove the window, sound, or desktop actions work. Try:

1. Install, open NOCA, ask "what is 9 plus 3".
2. "open notepad", "switch to notepad", "quit notepad" (expect a confirmation).
3. "volume to 30", "go dark", "take a screenshot", "lock my pc".
4. "weather in Rome", then "summarize this page".
5. Add a folder, create a file, recycle it, and look in the Recycle Bin.

## Develop

```powershell
python -m unittest discover -s windows/tests
python mac-local/train/make_data.py
python windows/router.py train --depth 19     # then: eval dev
```

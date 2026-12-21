# NOCA Mac

A local, voice-controlled assistant for Apple Silicon Macs, built on [NVIDIA NOCA](https://github.com/NVIDIA/NOCA)'s macOS controllers.
A small quantized model ([Qwen3-1.7B-4bit](https://huggingface.co/mlx-community/Qwen3-1.7B-4bit)) runs on-device with Apple MLX/Metal and picks a tool for each request: built-in browser, Safari, Finder search, Notes/Mail/Messages drafts, app launching, and offline Whisper dictation.

- **Private by default.** Inference and speech recognition run on your Mac. No accounts, no telemetry, no API keys. Web searches and browsing go to the sites you use (e.g. Google), like any browser.
- **Asks first.** Purchases, sends, deletes, logins and clicks in the browser need your confirmation.
- **Light.** About 1.2 GB for the model; one worker process; unloads under memory pressure. Built for 8 GB Macs.

## Install

Requires an Apple Silicon Mac, macOS 14+, Xcode Command Line Tools (`xcode-select --install`) and Python 3.12+.

```bash
git clone https://github.com/zyperize/noca-mac.git
cd noca-mac
./install.sh
open "NOCA Mac.app"
```

`install.sh` fetches NVIDIA's NOCA controllers, creates a Python environment, downloads the models (~1.2 GB), builds the app and checks the model responds. A walkthrough on first launch points you to each macOS setting (Microphone, Automation, Safari, Notifications).

## Use

- `⌃⌥Space` opens the assistant from anywhere; `⌘D` dictates.
- Try: “What is my screen resolution?”, “Open Calculator”, “Find me flights to Amsterdam”.
- **Your own model.** Tools ▸ AI model: keep the trained Qwen3 1.7B (with or without its router adapter), or choose *My own model* and enter any MLX repo from Hugging Face (e.g. `mlx-community/Qwen3-4B-4bit`) or a local folder. Nothing downloads until you press *Download & use*; the choice is saved only if the model passes a test generation. Custom models run without the trained adapter, so routing may be less accurate (Qwen3-0.6B-4bit tested: loads and answers). Command line: `NOCA_MODEL=<repo-or-folder> mac-local/.venv/bin/python mac-local/assistant.py --download`.
- Sidebar badge shows **Model running** after a successful self-test (also Activity ▸ Test model now, or `mac-local/.venv/bin/python mac-local/assistant.py --health`).
- Browser page ▸ **Use Safari** drives your real Safari. Reading pages back needs Safari ▸ Develop ▸ Allow JavaScript from Apple Events.

## Call it from other tools

Off by default. Switch on **Tools ▸ Let other apps and agents call NOCA**, then:

```bash
python3 mac-local/noca_remote.py "open youtube"        # one request, prints the replies
python3 mac-local/noca_remote.py --mcp                  # MCP stdio server (tool: noca_run) for Claude, Codex, Cursor
```

The API listens on `127.0.0.1` on a random port (published, with the token, only once it is listening), needs a private token stored in your user Library folder (mode 600), rejects browser origins, and runs requests through the same assistant as typing, so approvals and hard blocks still apply. It is not exposed to the internet; hosted assistants such as ChatGPT cannot reach it without a tunnel you set up yourself.

When a control has no accessibility label (Calculator keys), NOCA reads the window with on-device Vision OCR and presses the matching element.

## How it was tuned

The tool router is a LoRA fine-tune of the 1.7B model on ~500 synthetic requests (`AUG=1 python make_data.py`) (`mac-local/train/`). It lifted raw routing accuracy on the 36-prompt benchmark from 24/36 to 34/36 (the shipped adapter used round 2 of four, picked by that score, so treat it as an optimistic estimate). Rounds with more data or iterations got worse (overfit). The adapter is applied only to routing; chat uses the base model.

## Limits

A 1.7B model still gets facts wrong. Use it to operate your Mac, and check anything important it states from memory. The Tools page launchers need the upstream `noca` CLI, which this repo does not build.

## License

Apache-2.0. Depends on [NVIDIA/NOCA](https://github.com/NVIDIA/NOCA) (Apache-2.0), fetched at install time. "NOCA" is NVIDIA's project name; this is an independent community front end, not affiliated with or endorsed by NVIDIA. The routing adapter is a derivative of Qwen3-1.7B (Apache-2.0).

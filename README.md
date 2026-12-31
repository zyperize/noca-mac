# NOCA Mac

A local, voice-controlled assistant for Apple Silicon Macs, built on [NVIDIA NOCA](https://github.com/NVIDIA/NOCA)'s macOS controllers.
A small quantized model ([Qwen3-1.7B-4bit](https://huggingface.co/mlx-community/Qwen3-1.7B-4bit)) runs on-device with Apple MLX/Metal and picks a tool for each request: built-in browser, Safari, Finder search, Notes/Mail/Messages drafts, app launching, and offline Whisper dictation.

- **Private by default.** Inference and speech recognition run on your Mac. No accounts, no telemetry, no API keys. Web searches and browsing go to the sites you use (e.g. Google), like any browser.
- **Auto mode is on by default.** NOCA can search your home folder and carry out supported actions without asking each time, subject to macOS permissions and file exclusions. Turn Auto mode off under Tools to request confirmation. NOCA leaves payments, sending and other blocked actions to you.
- **Light.** About 1.2 GB for the model; one worker process; unloads under memory pressure. Built for 8 GB Macs.

## Install

Requires an Apple Silicon Mac, macOS 15+, Xcode Command Line Tools (`xcode-select --install`) and Python 3.12 or 3.13.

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
- **Your own model.** Tools ▸ AI model: keep the trained Qwen3 1.7B (with or without its trained router), or choose *My own model* and enter any MLX repo from Hugging Face (e.g. `mlx-community/Qwen3-4B-4bit`) or a local folder. Nothing downloads until you press *Download & use*; the choice is saved only if the model passes a test generation. Custom models run without the trained router, so routing may be less accurate (Qwen3-0.6B-4bit tested: loads and answers). Command line: `NOCA_MODEL=<repo-or-folder> mac-local/.venv/bin/python mac-local/assistant.py --download`.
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

Exact patterns ("volume to 30", "open youtube") run first. Everything else goes to a small classifier that reads the 1.7B model's own hidden state at layer 19 and returns a probability for each of 55 outcomes, including `unsupported`. Below 50% the app asks instead of guessing; an action it inferred needs 70% (90% for sleep, lock, Wi-Fi off and closing a tab). The classifier is a 228 KB file trained on about 3,300 written requests plus noisy copies; the language model itself is not modified.

The current numbers, including instant actions and a Qwen3-4B comparison, are in [docs/RESULTS.md](docs/RESULTS.md). The table below is the earlier 18-outcome router.

On 218 requests written before training and scored once at the end (`mac-local/tests/router/test.tsv`), counting "can't do that" and "what do you mean?" as the same answer:

| Router | Correct | Requests it can't do (35, unseen kinds) | Median time |
|---|---|---|---|
| Previous LoRA router with regexes | 67.0% | 1 | 713 ms |
| Plain 1.7B, old prompt, no regexes | 46.3% | not reported | 75 ms |
| **Classifier with exact patterns** | **94.0%** | **31** | **43 ms** |

A retrained LoRA (scale 2, one-line prompt) reached 95.9% without patterns, against 94.5% for the classifier alone: 3 requests apart, too close to call. Train and test requests share an author, so expect somewhat less on real use. Log real misses in `mac-local/tests/router/failures.tsv`.

Retrain (a few minutes on Apple Silicon): `cd mac-local/train && ../.venv/bin/python make_data.py && ../.venv/bin/python train_head.py`, then `../.venv/bin/python ../tests/router/eval.py plan dev`. Keep `test` for final comparisons.

## Limits

A 1.7B model still gets facts wrong. Use it to operate your Mac, and check anything important it states from memory. The Tools page launchers need the upstream `noca` CLI, which this repo does not build.

## License

Apache-2.0. Depends on [NVIDIA/NOCA](https://github.com/NVIDIA/NOCA) (Apache-2.0), fetched at install time. "NOCA" is NVIDIA's project name; this is an independent community front end, not affiliated with or endorsed by NVIDIA. The routing classifier is trained on hidden states of Qwen3-1.7B (Apache-2.0).

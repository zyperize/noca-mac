"""Small, offline, single-turn Mac assistant using NOCA's native provider."""
import argparse
from functools import cache
import os
import re
from pathlib import Path
import subprocess
import sys
import time

if "--download" not in sys.argv:  # models are fetched only by the explicit --download step
    os.environ["HF_HUB_OFFLINE"] = "1"
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "controllers"))
DEFAULT_MODEL = "mlx-community/Qwen3-1.7B-4bit"
WHISPER = "Systran/faster-whisper-tiny.en"
# Pinned: a changed upload cannot reach this Mac. Custom models are the user's own choice and are not pinned.
REVISIONS = {DEFAULT_MODEL: "3b1b1768f8f8cf8351c712464f906e86c2b8269e", WHISPER: "0d3d19a32d3338f10357c0889762bd8d64bbdeba"}
# Settings ▸ AI model sets NOCA_MODEL (Hugging Face MLX repo id or a local folder) and NOCA_ADAPTER=off.
MODEL = os.environ.get("NOCA_MODEL", "").strip() or DEFAULT_MODEL
APPS = {
    "calculator": "com.apple.calculator", "notes": "com.apple.Notes",
    "calendar": "com.apple.iCal", "safari": "com.apple.Safari",
    "textedit": "com.apple.TextEdit", "finder": "com.apple.finder",
}
TOOLS = ["display", "cursor", "windows", "time", *APPS, "chat"]


@cache
def brain():
    from mlx_lm import load
    return load(MODEL, revision=REVISIONS.get(MODEL))


def generate(system, request, limit, think=False):
    from mlx_lm import generate as infer
    model, tokenizer = brain()
    prompt = tokenizer.apply_chat_template(
        [{"role": "system", "content": system}, {"role": "user", "content": request}],
        tokenize=False, add_generation_prompt=True, enable_thinking=think)
    out = infer(model, tokenizer, prompt=prompt, max_tokens=limit, verbose=False)
    return re.sub(r"<think>.*?(</think>|$)", "", out, flags=re.S).strip()


TRAIN = Path(__file__).resolve().parent / "train"
# The default model's classifier, or the one trained for this model (train_head.py writes them), if any.
HEAD = TRAIN / "router_head.npz" if MODEL == DEFAULT_MODEL else TRAIN / "heads" / (MODEL.rstrip("/").split("/")[-1] + ".npz")


@cache
def _router(system, depth, taps=()):
    """Runs the first `depth` layers of the resident model; the fixed prompt is cached so a call only pays for the request."""
    import mlx.core as mx
    from mlx_lm.models.base import create_attention_mask
    from mlx_lm.models.cache import make_prompt_cache, trim_prompt_cache
    model, tokenizer = brain()
    inner = model.model
    kv = make_prompt_cache(model)[:depth]

    def run(ids):
        h = inner.embed_tokens(mx.array([ids]))
        mask = create_attention_mask(h, kv[0])
        seen = {}  # training compares several depths from one pass
        for n, (layer, c) in enumerate(zip(inner.layers, kv), 1):
            h = layer(h, mask, c)
            if n in taps:
                seen[n] = h[0, -1].astype(mx.float32)
        return seen if taps else h[0, -1].astype(mx.float32)

    def text(request):
        return tokenizer.apply_chat_template([{"role": "system", "content": system}, {"role": "user", "content": request}],
                                             tokenize=False, add_generation_prompt=True, enable_thinking=False)
    encode = lambda s: tokenizer.encode(s, add_special_tokens=False)
    prefix = text("\0").split("\0")[0]
    mx.eval(run(encode(prefix)))

    def hidden(request):
        ids = encode(text(request)[len(prefix):])
        h = run(ids)
        mx.eval(h)
        trim_prompt_cache(kv, len(ids))
        return h
    return hidden


@cache
def _head():
    """The trained classifier, or None when it does not match the chosen model."""
    import mlx.core as mx
    if os.environ.get("NOCA_ADAPTER") == "off" or not HEAD.exists():
        return None
    d = mx.load(str(HEAD))
    return d["weight"].astype(mx.float32), d["bias"].astype(mx.float32), int(d["depth"].item()), bytes(d["labels"].tolist()).decode().split()


def label_probs(system, request):
    """{label: probability} for a request, or None when there is no classifier for this model."""
    import mlx.core as mx
    if _head() is None:
        return None
    weight, bias, depth, labels = _head()
    return dict(zip(labels, mx.softmax(weight @ _router(system, depth)(request) + bias).tolist()))


def health():
    """Prove the model really generates: one tiny round trip."""
    import resource
    start = time.monotonic()
    out = generate("Reply with exactly: PONG", "ping", 6)
    ms = round((time.monotonic() - start) * 1000)
    rss = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1_000_000
    ok = "PONG" in out.upper()
    return f"{'OK' if ok else 'FAIL'} · {MODEL.split('/')[-1]} · {ms} ms · {rss} MB · reply: {out[:20]!r}"


def route(request):
    choice = generate(
        "Classify the request. Output exactly one label. display = screen size or resolution. "
        "cursor = mouse location. windows = list visible apps. time = current time or date. "
        "For a request to open or focus a supported app output its lowercase name. "
        "For anything else output chat. Allowed labels: " + ", ".join(TOOLS),
        request, 10).lower().strip(". ")
    return choice if choice in TOOLS else "chat"


def observe(tool):
    from computer_controller.platforms.macos.native import PyObjCMacNativeApi
    api = PyObjCMacNativeApi()
    deadline = time.monotonic_ns() + 3_000_000_000
    if tool == "display":
        return ". ".join(f"Display {d.display_id} is {d.bounds.width} by "
                         f"{d.bounds.height} points at {d.scale:g}x scale"
                         for d in api.screen_geometry(deadline).displays)
    if tool == "cursor":
        p = api.cursor(deadline)
        return f"The pointer is at {p.x}, {p.y}."
    names = sorted({w.app_name for w in api.windows(deadline)
                    if w.layer == 0 and w.on_screen and w.app_name})
    return "Visible apps include " + ", ".join(names) if names else "No visible apps detected."


def approve(action, preview):
    if preview or not sys.stdin.isatty():
        return False
    return input(action + " [y/N] ").strip().lower() == "y"


def answer(request, preview=False):
    tool = route(request)
    if tool in APPS:
        if not approve(f"Open {tool}?", preview):
            return f"Proposed opening {tool}. No action taken."
        subprocess.run(["/usr/bin/open", "-b", APPS[tool]], check=True)
        return f"Requested {tool}."
    return run_tool(tool, request)


# Only these need the model to work something out before answering; thinking roughly triples the wait.
HARD = re.compile(r"\b(?:solve|prove|calculate|compute|step by step|why does|work out|puzzle|riddle|how many|compare)\b|\d\s*[-+*/^=]\s*\d", re.I)


def run_tool(tool, request):
    if tool == "time":
        return time.strftime("%A, %B %d, %Y, %I:%M %p")
    if tool == "chat":
        return generate("You are NOCA, a sharp, direct assistant on the user's Mac. Answer the question "
                        "in 1-4 plain sentences. Give the answer first. Fix obvious typos silently. "
                        "If you are not sure of a fact, say so instead of guessing; never invent dates, "
                        "numbers or names. Never claim to have opened, searched or changed anything. "
                        "You run on the user's Mac and can open apps, search the web and files, open Messages drafts, "
                        "play YouTube and control volume and windows; never say you are not on their Mac or cannot text or "
                        "open things. If a request needs a tool you lack, say what you can do instead.", request,
                        600 if HARD.search(request) else 256, think=bool(HARD.search(request)))
    return observe(tool)


@cache
def ears():
    from faster_whisper import WhisperModel
    return WhisperModel(WHISPER, revision=REVISIONS[WHISPER], device="cpu", compute_type="int8", local_files_only=True)


def transcribe(source=None):
    if source is None:
        import numpy as np
        import sounddevice as sd
        chunks = []
        def record(data, frames, timing, status):
            chunks.append(data[:, 0].copy())
        with sd.InputStream(samplerate=16000, channels=1, dtype="float32", callback=record):
            print("Listening for up to 30 seconds. Press Return to finish.", flush=True)
            import select
            if select.select([sys.stdin], [], [], 30)[0]:
                sys.stdin.readline()
        if not chunks:
            return ""
        source = np.concatenate(chunks)
    parts, _ = ears().transcribe(source, language="en", beam_size=1, vad_filter=True)
    return "".join(p.text for p in parts).strip()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("request", nargs="?")
    parser.add_argument("--audio", help="Transcribe a local audio file as a command")
    parser.add_argument("--health", action="store_true", help="Load the model and prove it generates")
    parser.add_argument("--download", action="store_true", help="Fetch the configured model, then run --health")
    parser.add_argument("--speak", action="store_true")
    parser.add_argument("--preview", action="store_true", help="Disable all app and clipboard changes")
    args = parser.parse_args()
    if args.download:
        from huggingface_hub import snapshot_download
        if not Path(MODEL).is_dir():
            print("Downloaded to", snapshot_download(MODEL, revision=REVISIONS.get(MODEL)), flush=True)
        snapshot_download(WHISPER, revision=REVISIONS[WHISPER])
    if args.health or args.download:
        line = health()
        print(line)
        sys.exit(0 if line.startswith("OK") else 1)
    once = args.request is not None or args.audio is not None
    if not once:
        print("NOCA Mac • Type a question or press Return to talk.\n"
              "/dictate records text for the clipboard • /quit exits")
    while True:
        try:
            line = (args.request or "") if once else input("\nYou › ").strip()
            if not once and line == "/quit":
                return
            dictate = line == "/dictate" and not once
            if args.audio or not line or dictate:
                line = transcribe(args.audio)
                print("Heard ›", line)
                if not line:
                    if once:
                        raise ValueError("No speech detected")
                    continue
                if dictate:
                    if approve("Replace clipboard with this text?", args.preview):
                        subprocess.run(["/usr/bin/pbcopy"], input=line, text=True, check=True)
                    continue
            reply = answer(line[:2000], args.preview)
            print("Mac ›", reply)
            if args.speak:
                subprocess.run(["/usr/bin/say"], input=reply, text=True, check=True)
            if once:
                return
        except (KeyboardInterrupt, EOFError):
            return
        except Exception as exc:
            if once:
                raise
            print("Could not complete request:", exc, file=sys.stderr)


if __name__ == "__main__":
    main()

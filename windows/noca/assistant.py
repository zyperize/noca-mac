"""Windows model engine. Stands in for mac-local/assistant.py, so planner.py and worker.py run unchanged.

llama.cpp's llama-server runs on loopback with a random key: one process for text, one for the router
(a copy cut after the layer the router head was trained on)."""
import atexit
import json
import os
import re
import secrets
import socket
import subprocess
import time
import urllib.request
from functools import cache
from pathlib import Path

from truncate import truncate

HERE = Path(__file__).resolve().parent
HOME = Path(os.environ.get("NOCA_HOME") or Path(os.environ.get("LOCALAPPDATA") or Path.home()) / "NOCA")
MODEL_FILE = Path(os.environ.get("NOCA_GGUF") or HOME / "models" / "Qwen3-1.7B-Q4_K_M.gguf")
SERVER = os.environ.get("NOCA_LLAMA_SERVER") or str(HOME / "llama" / "llama-server.exe")
HEAD = HERE.parent / "router_head.npz"
APPS, TOOLS = {}, []  # worker.py looks these up; Windows apps are launched by skills.py
NOWINDOW = 0x08000000 if os.name == "nt" else 0
_direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # loopback must never go through a proxy


@cache
def _server(router_depth=None):
    """Start one llama-server and return (base url, key). router_depth: serve embeddings from that layer."""
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    key = secrets.token_hex(24)
    model = MODEL_FILE
    if router_depth:  # a copy of the model cut after that layer, made once
        model = MODEL_FILE.with_name(f"{MODEL_FILE.stem}.router{router_depth}.gguf")
        if not model.exists():
            truncate(MODEL_FILE, model, router_depth)
    args = [SERVER, "-m", str(model), "--host", "127.0.0.1", "--port", str(port), "-c", "4096", "-np", "1", "--no-webui"]
    if router_depth:
        args += ["--embedding", "--pooling", "last", "-b", "1024", "-ub", "1024"]
    else:
        args += ["--jinja"]
    HOME.mkdir(parents=True, exist_ok=True)
    log = open(HOME / f"llama-{'router' if router_depth else 'chat'}.log", "w")
    proc = subprocess.Popen(args, env={**os.environ, "LLAMA_API_KEY": key}, stdout=log, stderr=log, creationflags=NOWINDOW)
    atexit.register(proc.kill)
    base = f"http://127.0.0.1:{port}"
    for _ in range(600):
        if proc.poll() is not None:
            raise RuntimeError(f"The model server stopped. See {log.name}")
        try:
            _direct.open(base + "/health", timeout=2).close()
            return base, key
        except OSError:
            time.sleep(0.3)
    proc.kill()
    raise RuntimeError("The model server did not start in time.")


def _post(server, path, body):
    base, key = server
    request = urllib.request.Request(base + path, json.dumps(body).encode(),
                                     {"Content-Type": "application/json", "Authorization": "Bearer " + key})
    with _direct.open(request, timeout=300) as reply:
        return json.load(reply)


def generate(system, request, limit, think=False):
    out = _post(_server(), "/v1/chat/completions", {
        "messages": [{"role": "system", "content": system}, {"role": "user", "content": request}],
        "max_tokens": limit, "temperature": 0, "chat_template_kwargs": {"enable_thinking": think}})
    text = out["choices"][0]["message"].get("content") or ""
    return re.sub(r"<think>.*?(</think>|$)", "", text, flags=re.S).strip()


def router_prompt(system, request):
    request = request.replace("<|", "< |")  # typed text must not become chat-template tokens
    head = f"<|im_start|>system\n{system}<|im_end|>\n" if system else ""
    return f"{head}<|im_start|>user\n{request}<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n"


def hidden(system, request, depth):
    out = _post(_server(depth), "/embedding", {"content": router_prompt(system, request), "embd_normalize": -1})
    row = out[0]["embedding"]
    return row[0] if isinstance(row[0], list) else row


@cache
def _head():
    if not HEAD.exists():
        return None
    import numpy as np
    d = np.load(HEAD)
    return (d["weight"].astype("float32"), d["bias"].astype("float32"), int(d["depth"]),
            str(d["labels"]).split(), bool(d["system"]))


def label_probs(system, request):
    if _head() is None:
        return None
    import numpy as np
    weight, bias, depth, labels, use_system = _head()
    z = weight @ np.array(hidden(system if use_system else "", request, depth), dtype="float32") + bias
    p = np.exp(z - z.max())
    return dict(zip(labels, (p / p.sum()).tolist()))


def health():
    start = time.monotonic()
    out = generate("Reply with exactly: PONG", "ping", 6)
    ms = round((time.monotonic() - start) * 1000)
    routed = label_probs(__import__("planner").INSTRUCTIONS, "what time is it")
    ok = "PONG" in out.upper()
    router = max(routed, key=routed.get) if routed else "no trained head, using patterns"
    return f"{'OK' if ok else 'FAIL'} · {MODEL_FILE.name} · {ms} ms · router: {router}"


CHAT = ("You are NOCA, a sharp, direct assistant on the user's Windows PC. Answer the question in 1-4 plain sentences. "
        "Give the answer first. Fix obvious typos silently. If you are not sure of a fact, say so instead of guessing; "
        "never invent dates, numbers or names. Never claim to have opened, searched or changed anything. You run on the "
        "user's PC and can open apps, search the web and files, and control volume and windows. If a request needs a "
        "tool you lack, say what you can do instead.")


def run_tool(tool, request):
    if tool == "time":
        return time.strftime("%A, %B %d, %Y, %I:%M %p")
    if tool == "chat":
        return generate(CHAT, request, 600)
    import skills
    return skills.observe(tool)


def transcribe(source=None):
    raise ValueError("Dictation is not ported to Windows. Press Win+H to use Windows voice typing.")

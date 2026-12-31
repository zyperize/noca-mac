"""The whole app planner with a real model: e2e.py OUT.jsonl [--root mac-local-dir] [--chat] [--head FILE]
--root points at another checkout's mac-local, so before and after run on identical requests."""
import argparse, json, platform, os, statistics, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent
a = argparse.ArgumentParser()
a.add_argument("out"); a.add_argument("--root", default=str(here.parents[1])); a.add_argument("--head"); a.add_argument("--chat", action="store_true"); a.add_argument("--chat-only", action="store_true"); a.add_argument("--routing-only", action="store_true", help="skip text generation (too slow on CPU for 4B)")
o = a.parse_args()
sys.path.insert(0, o.root)
import assistant, planner
sys.path.append(str(here))
import cpu
if o.head:
    assistant.HEAD = Path(o.head).resolve()

source = (here.parent / "skills" / "eval.py").read_text()
start = source.index("WANT = {") + len("WANT = ")
WANT = eval(source[start:source.index("\n}\n", start) + 2])
CHAT = ["what is 17 times 23", "explain photosynthesis in two sentences", "what's the capital of Australia",
        "write a short text telling Sam I'm running 10 minutes late", "what is the difference between RAM and storage",
        "who wrote Romeo and Juliet", "give me a dinner idea with eggs and rice", "what does a VPN do"]

log = open(o.out, "w")
record = lambda **row: (log.write(json.dumps(row) + "\n"), log.flush())
t = time.monotonic(); assistant.brain(); load = time.monotonic() - t
if o.routing_only:
    assistant.generate = lambda *args, **kw: "stub"
    cpu.on_this_machine(int(assistant._head()[2]))
else:
    cpu.on_this_machine()
planner.plan("how are you")  # warm up: the cached prompt is built once
summary = {"model": assistant.MODEL.rstrip("/").split("/")[-1], "load_s": round(load, 2), "machine": f"{platform.system()} {platform.machine()} {os.cpu_count()} CPUs"}


def stats(ms):
    ms = sorted(ms)
    return {"median_ms": round(statistics.median(ms), 2), "mean_ms": round(statistics.fmean(ms), 1), "p95_ms": round(ms[int(.95 * (len(ms) - 1))], 1)}


for suite in () if o.chat_only else ("skills/dev", "skills/holdout", "router/test"):
    rows = [(l.split("\t")[0], l.split("\t")[-1]) for l in (here.parent / f"{suite}.tsv").read_text().splitlines()]
    hit = total = fired = others = 0
    ms = []
    for gold, q in rows:
        t = time.monotonic()
        try:
            plan = json.loads(planner.plan(q))
        except Exception as e:
            plan = {"tool": "error", "arg": str(e)}
        ms.append((time.monotonic() - t) * 1000)
        tool, got = plan["tool"], f"{plan['tool']} {plan['arg']}".strip()
        if suite == "router/test":
            golds = gold.split("|")
            # written before these actions existed: an action it can now do was "unsupported" then
            seen = "unsupported" if tool in ("skill", "calc") and "skill" not in golds else tool
            total += 1; ok = seen in golds or (seen in ("unsupported", "clarify") and bool({"unsupported", "clarify"} & set(golds))); hit += ok
        elif gold == "other":
            others += 1; ok = tool not in ("skill", "calc"); fired += not ok
        else:
            total += 1; ok = any(got == w[:-1] if w.endswith("$") else got.startswith(w) for w in WANT[gold]); hit += ok
        record(suite=suite, q=q, gold=gold, got=got, then=plan.get("then", ""), ok=ok, ms=round(ms[-1], 2))
    summary[suite] = {"correct": hit, "n": total, "false_actions": fired, "others": others, **stats(ms)}
    print(suite, summary[suite], flush=True)

if o.chat or o.chat_only:
    ms = []
    for q in CHAT:
        t = time.monotonic(); got = assistant.run_tool("chat", q); ms.append((time.monotonic() - t) * 1000)
        record(suite="chat", q=q, got=got, ms=round(ms[-1]))
        print("chat", round(ms[-1]), q, flush=True)
    summary["chat"] = {"n": len(ms), "total_s": round(sum(ms) / 1000, 1), **stats(ms)}
    print("chat", summary["chat"])
record(summary=summary)
print(json.dumps(summary))

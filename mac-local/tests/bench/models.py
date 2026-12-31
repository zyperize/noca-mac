"""Benchmark one model and keep every output.  models.py OUT.jsonl [--head FILE] [--chat-think]
Set NOCA_MODEL to pick the model. Writes one JSON line per request, then a summary line."""
import argparse, json, os, platform, resource, statistics, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parents[1]))
import assistant, planner
import mlx.core as mx

a = argparse.ArgumentParser()
a.add_argument("out"); a.add_argument("--head"); a.add_argument("--skip-chat", action="store_true"); a.add_argument("--skip-route", action="store_true")
o = a.parse_args()
if o.head:
    assistant.HEAD = Path(o.head).resolve()
CHAT = ["what is 17 times 23", "explain photosynthesis in two sentences", "what's the capital of Australia",
        "write a short text telling Sam I'm running 10 minutes late", "what is the difference between RAM and storage",
        "how do I take a screenshot on a mac", "who wrote Romeo and Juliet", "give me a dinner idea with eggs and rice",
        "if a train goes 120 km in 90 minutes what is its speed in km/h", "translate good morning into Spanish",
        "what does a VPN do", "name three uses for baking soda"]
log = open(o.out, "w")
record = lambda **row: (log.write(json.dumps(row) + "\n"), log.flush())
started = time.monotonic()
assistant.brain()
summary = {"model": assistant.MODEL.rstrip("/").split("/")[-1], "load_s": round(time.monotonic() - started, 2),
           "device": str(mx.default_device()), "machine": f"{platform.system()} {platform.machine()} {os.cpu_count()} CPUs"}


def rows(path):
    out = []
    for line in (here.parent / path).read_text().splitlines():
        cells = line.split("\t")
        out.append((cells[0].split("|"), cells[-1]))
    return out


if not o.skip_route and assistant.label_probs(planner.INSTRUCTIONS, "what time is it"):
    for suite in ("router/dev", "router/test"):
        hits, ms = [], []
        for gold, q in rows(suite + ".tsv"):
            t = time.monotonic(); p = assistant.label_probs(planner.INSTRUCTIONS, q); ms.append((time.monotonic() - t) * 1000)
            label = max(p, key=p.get)
            # these sets predate the action labels: then an action was "unsupported"
            got = "unsupported" if label in planner.ACTIONS else label
            ok = got in gold or (got in ("unsupported", "clarify") and bool({"unsupported", "clarify"} & set(gold)))
            hits.append(ok)
            record(suite=suite, q=q, gold=gold, got=label, p=round(p[label], 4), ok=ok, ms=round(ms[-1], 1))
        summary[suite] = {"correct": sum(hits), "n": len(hits), "median_ms": round(statistics.median(ms)), "p95_ms": round(sorted(ms)[int(.95 * len(ms))])}
    # the whole planner, as the app runs it, on the blind action sets
    source = (here.parent / "skills" / "eval.py").read_text()
    start = source.index("WANT = {") + len("WANT = ")
    WANT = eval(source[start:source.index("\n}\n", start) + 2])
    for suite in ("skills/dev", "skills/holdout"):
        hit = total = fired = others = 0
        ms = []
        for gold, q in rows(suite + ".tsv"):
            intent = gold[0]
            t = time.monotonic()
            tool = "skill" if planner.any_skill(q) else "calc" if planner.rules.answer(q) else planner.tool_for(q)
            arg = planner.argument(tool, q) if tool in ("skill", "calc") else ""
            ms.append((time.monotonic() - t) * 1000)
            got = f"{tool} {arg}".strip()
            if intent == "other":
                others += 1; ok = tool not in ("skill", "calc"); fired += not ok
            else:
                total += 1; ok = any(got == w[:-1] if w.endswith("$") else got.startswith(w) for w in WANT[intent]); hit += ok
            record(suite=suite, q=q, gold=intent, got=got, ok=ok, ms=round(ms[-1], 2))
        summary[suite] = {"correct": hit, "n": total, "false_actions": fired, "others": others, "median_ms": round(statistics.median(ms), 2)}

if not o.skip_chat:
    from mlx_lm import stream_generate
    model, tok = assistant.brain()
    for think in (True, False):
        secs, rates = [], []
        for q in CHAT:
            prompt = tok.apply_chat_template([{"role": "system", "content": "You are NOCA, a sharp, direct assistant. Answer in 1-4 plain sentences."},
                                              {"role": "user", "content": q}], tokenize=False, add_generation_prompt=True, enable_thinking=think)
            t = time.monotonic(); first = None; text = ""; last = None
            for r in stream_generate(model, tok, prompt, max_tokens=600 if think else 256):
                first = first or time.monotonic() - t
                text += r.text; last = r
            secs.append(time.monotonic() - t); rates.append(last.generation_tps)
            record(suite=f"chat think={think}", q=q, got=text, seconds=round(secs[-1], 2), first_token_s=round(first, 2),
                   tokens=last.generation_tokens, tps=round(last.generation_tps, 1))
        summary[f"chat think={think}"] = {"median_s": round(statistics.median(secs), 2), "total_s": round(sum(secs), 1), "tokens_per_s": round(statistics.median(rates), 1)}

summary["peak_mlx_mb"] = round(mx.get_peak_memory() / 1e6)
summary["peak_rss_mb"] = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // (1000 if platform.system() == "Linux" else 1_000_000)
record(summary=summary)
print(json.dumps(summary, indent=1))

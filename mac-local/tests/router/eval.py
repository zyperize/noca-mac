"""Router eval. Raw model labels: eval.py raw SUITE [--adapter DIR|none] [--model REPO] [--prompt FILE]
Whole planner (regex + model): eval.py plan SUITE [same options]
Reports strict accuracy, accuracy with unsupported/clarify merged (the old router has no `unsupported`),
per-label recall/precision, confusions and calibration. `test` is for final comparisons only."""
import argparse, collections, json, os, statistics, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parents[1]))
a = argparse.ArgumentParser()
a.add_argument("mode", choices=["raw", "plan"]); a.add_argument("suite")
a.add_argument("--adapter"); a.add_argument("--model"); a.add_argument("--prompt"); a.add_argument("--out"); a.add_argument("--quiet", action="store_true")
o = a.parse_args()
if o.model: os.environ["NOCA_MODEL"] = o.model
if o.adapter == "none": os.environ["NOCA_ADAPTER"] = "off"
import assistant, planner
if o.adapter and o.adapter != "none": assistant.ADAPTER = Path(o.adapter).resolve()
import mlx.core as mx
if o.prompt: planner.INSTRUCTIONS = Path(o.prompt).read_text().strip()
LABELS = [l.split(":")[0] for l in planner.INSTRUCTIONS.split("Examples")[0].splitlines()[1:] if ":" in l]
ABSTAIN = {"unsupported", "clarify"}
rows = [l.split("\t") for l in (here / f"{o.suite}.tsv").read_text().splitlines()]
rows = [(r[0].split("|"), r[1] if len(r) > 2 else "fast", r[2] if len(r) > 2 else "fast", r[-1]) for r in rows]
if o.mode == "raw": rows = [r for r in rows if set(r[0]) & set(LABELS + ["unsupported"])]
predict = (lambda q: assistant.label_probs(planner.INSTRUCTIONS, q, LABELS)) if o.mode == "raw" else (lambda q: {planner.tool_for(q): 1.0})
predict("what time is it")
res, ms = [], []
for gold, style, intent, q in rows:
    t = time.monotonic(); p = predict(q); ms.append((time.monotonic() - t) * 1000)
    best = max(p, key=p.get)
    ok = best in gold
    merged = ok or (best in ABSTAIN and bool(ABSTAIN & set(gold)))
    res.append(dict(q=q, gold="|".join(gold), style=style, intent=intent, got=best, p=round(p[best], 4), ok=ok, merged=merged))
n = len(res); acc = lambda rs, k="ok": f"{sum(r[k] for r in rs)}/{len(rs)} ({100*sum(r[k] for r in rs)/max(1,len(rs)):.1f}%)"
print(f"== {o.mode} {o.suite} model={assistant.MODEL.split('/')[-1]} adapter={o.adapter or 'shipped'}")
print("strict", acc(res), "| abstain-merged", acc(res, "merged"), f"| median {statistics.median(ms):.0f} ms p95 {sorted(ms)[int(.95*n)]:.0f} ms | peak MLX {mx.get_peak_memory()/1e6:.0f} MB")
for key in ("style",):
    g = collections.defaultdict(list)
    for r in res: g[r[key]].append(r)
    print("by style (merged):", ", ".join(f"{k} {acc(v,'merged')}" for k, v in sorted(g.items())))
wrong_web = [r for r in res if r["got"] == "web" and not r["ok"]]
print("wrongly sent to web:", len(wrong_web))
if not o.quiet:
    got = collections.Counter(r["got"] for r in res)
    g = collections.defaultdict(list)
    for r in res: g[r["gold"].split("|")[0]].append(r)
    print(f"{'label':12} recall     precision  confused with")
    for k, v in sorted(g.items()):
        tp = sum(r["ok"] for r in res if r["got"] == k)
        print(f"{k:12} {sum(r['ok'] for r in v):2}/{len(v):<2}      {tp}/{got[k]:<6} ", dict(collections.Counter(r["got"] for r in v if not r["ok"])))
if o.mode == "raw":
    ece = 0
    for lo, hi in ((0, .5), (.5, .7), (.7, .9), (.9, .99), (.99, 1.01)):
        b = [r for r in res if lo <= r["p"] < hi]
        if b:
            c, m = sum(r["p"] for r in b) / len(b), sum(r["ok"] for r in b) / len(b)
            ece += len(b) / n * abs(c - m); print(f"  confidence {lo:.2f}-{min(hi,1):.2f}: n={len(b):3} mean p={c:.2f} accuracy={m:.2f}")
    print(f"  ECE {ece:.3f}")
if o.out: Path(o.out).write_text("".join(json.dumps(r) + "\n" for r in res))

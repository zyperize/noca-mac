"""Train the router: a linear classifier on the frozen base model's hidden state. No LoRA.
Usage: make_data.py, then train_head.py [--depths 19 | 15,19,23] [--wd 0.01] [--out FILE]
With several depths, one pass reads them all and the best on the validation rows is saved."""
import argparse, json, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
sys.path.append(str(here.parent / "tests" / "bench"))
import mlx.core as mx, mlx.nn as nn, mlx.optimizers as optim
import assistant, planner, cpu
a = argparse.ArgumentParser()
a.add_argument("--depths", default="19"); a.add_argument("--wd", type=float, default=0.01)
a.add_argument("--steps", type=int, default=400); a.add_argument("--out", default=str(assistant.HEAD))
o = a.parse_args()
depths = [int(d) for d in o.depths.split(",")]
load = lambda f: [(m[1]["content"], m[2]["content"]) for m in (json.loads(l)["messages"] for l in open(here / f))]
train, valid = load("train.jsonl"), load("valid.jsonl")
labels = sorted({l for _, l in train})
cpu.on_this_machine(max(depths))  # no effect on a Mac
hidden = assistant._router(planner.INSTRUCTIONS, max(depths), tuple(depths))
t = time.time()


def features(rows):
    out = []
    for i, (q, _) in enumerate(rows):
        out.append(hidden(q))
        mx.eval(out[-1])
        if i % 250 == 0:
            print(f"  {i}/{len(rows)} rows, {time.time() - t:.0f}s", flush=True)
    return {d: mx.stack([h[d] for h in out]) for d in depths}


XS, VS = features(train), features(valid)
y, vy = (mx.array([labels.index(l) for _, l in rows]) for rows in (train, valid))
best = None
for depth in depths:
    X, V = XS[depth], VS[depth]
    mean, std = X.mean(0), mx.sqrt(X.var(0)) + 1e-3
    X, V = (X - mean) / std, (V - mean) / std
    head = nn.Linear(X.shape[1], len(labels)); head.weight = head.weight * 0
    opt = optim.Adam(1e-3)
    step = nn.value_and_grad(head, lambda m: nn.losses.cross_entropy(m(X), y, reduction="mean") + o.wd * (m.weight ** 2).sum())
    for _ in range(o.steps):
        loss, g = step(head); opt.update(head, g); mx.eval(head.parameters(), opt.state)
    acc = lambda F, t: (mx.argmax(head(F), 1) == t).astype(mx.float32).mean().item()
    score = acc(V, vy)
    print(f"depth {depth} wd {o.wd}: {len(train)} rows, {len(labels)} labels, loss {loss.item():.3f}, train {acc(X, y):.3f}, valid {score:.3f}", flush=True)
    if best is None or score > best[0]:
        weight = head.weight / std  # fold the feature scaling in so inference is one matrix product
        best = score, depth, weight, head.bias - weight @ mean
score, depth, weight, bias = best
Path(o.out).parent.mkdir(exist_ok=True)
mx.savez(o.out, weight=weight.astype(mx.float16), bias=bias.astype(mx.float32),
         depth=mx.array(depth), labels=mx.array(list(" ".join(labels).encode())))
print(f"saved depth {depth} to {o.out} in {time.time() - t:.0f}s")

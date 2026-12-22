"""Train the router: a linear classifier on the frozen base model's hidden state. No LoRA, about a minute.
Usage: make_data.py, then train_head.py [--depth 19] [--wd 0.01] [--out router_head.npz]"""
import argparse, json, sys, time
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import mlx.core as mx, mlx.nn as nn, mlx.optimizers as optim
import assistant, planner
a = argparse.ArgumentParser()
a.add_argument("--depth", type=int, default=19); a.add_argument("--wd", type=float, default=0.01)
a.add_argument("--steps", type=int, default=400); a.add_argument("--out", default=str(assistant.HEAD))
o = a.parse_args()
load = lambda f: [(m[1]["content"], m[2]["content"]) for m in (json.loads(l)["messages"] for l in open(here / f))]
train, valid = load("train.jsonl"), load("valid.jsonl")
labels = sorted({l for _, l in train})
hidden = assistant._router(planner.INSTRUCTIONS, o.depth)
t = time.time()
X, V = (mx.stack([hidden(q) for q, _ in rows]) for rows in (train, valid))
y, vy = (mx.array([labels.index(l) for _, l in rows]) for rows in (train, valid))
mean, std = X.mean(0), mx.sqrt(X.var(0)) + 1e-3
X, V = (X - mean) / std, (V - mean) / std
head = nn.Linear(X.shape[1], len(labels)); head.weight = head.weight * 0
opt = optim.Adam(1e-3)
step = nn.value_and_grad(head, lambda m: nn.losses.cross_entropy(m(X), y, reduction="mean") + o.wd * (m.weight ** 2).sum())
for _ in range(o.steps):
    loss, g = step(head); opt.update(head, g); mx.eval(head.parameters(), opt.state)
acc = lambda F, t: (mx.argmax(head(F), 1) == t).astype(mx.float32).mean().item()
print(f"depth {o.depth} wd {o.wd}: {len(train)} rows in {time.time()-t:.0f}s, loss {loss.item():.3f}, train {acc(X, y):.3f}, valid {acc(V, vy):.3f}")
# fold the feature scaling into the weights so inference is one matrix product
weight = head.weight / std
mx.savez(o.out, weight=weight.astype(mx.float16), bias=(head.bias - weight @ mean).astype(mx.float32),
         depth=mx.array(o.depth), labels=mx.array(list(" ".join(labels).encode())))

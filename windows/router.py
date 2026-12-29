"""Train and measure the Windows router.

router.py train --depth 19 [--no-system] [--wd 0.01]     writes router_head.npz (run mac-local/train/make_data.py first)
router.py eval dev|test                                  what the app does: exact patterns, then the classifier
Tune on dev only. test is frozen and is for the final measurement."""
import argparse
import hashlib
import json
import statistics
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAC = HERE.parent / "mac-local"
sys.path.insert(0, str(MAC))
sys.path.insert(0, str(HERE / "noca"))

import numpy as np

import assistant
import planner


def rows(name):
    lines = (MAC / "train" / f"{name}.jsonl").read_text().splitlines()
    return [(m[1]["content"], m[2]["content"]) for m in (json.loads(line)["messages"] for line in lines)]


def train(a):
    train_rows, valid_rows = rows("train"), rows("valid")
    labels = sorted({label for _, label in train_rows})
    system = "" if a.no_system else planner.INSTRUCTIONS
    cache = HERE / f".cache-{a.depth}-{int(bool(system))}.npz"
    key = hashlib.sha256(json.dumps([train_rows, valid_rows, system]).encode()).hexdigest()
    saved = np.load(cache) if cache.exists() else None
    if saved is not None and str(saved["key"]) == key:
        X, V = saved["X"], saved["V"]
    else:
        start = time.time()
        X, V = (np.array([assistant.hidden(system, q, a.depth) for q, _ in part], "float32") for part in (train_rows, valid_rows))
        np.savez(cache, X=X, V=V, key=key)
        print(f"features in {time.time() - start:.0f} s")
    y, vy = (np.array([labels.index(label) for _, label in part]) for part in (train_rows, valid_rows))
    mean, std = X.mean(0), X.std(0) + 1e-3
    X, V = (X - mean) / std, (V - mean) / std
    params = [np.zeros((len(labels), X.shape[1]), "float32"), np.zeros(len(labels), "float32")]
    m, v = [np.zeros_like(p) for p in params], [np.zeros_like(p) for p in params]
    onehot = np.eye(len(labels), dtype="float32")[y]
    for step in range(1, a.steps + 1):  # softmax regression with Adam, same recipe as mac-local/train/train_head.py
        z = X @ params[0].T + params[1]
        p = np.exp(z - z.max(1, keepdims=True))
        err = (p / p.sum(1, keepdims=True) - onehot) / len(X)
        grads = [err.T @ X + 2 * a.wd * params[0], err.sum(0)]
        for i, g in enumerate(grads):
            m[i] = 0.9 * m[i] + 0.1 * g
            v[i] = 0.999 * v[i] + 0.001 * g * g
            params[i] -= 1e-3 * (m[i] / (1 - 0.9 ** step)) / (np.sqrt(v[i] / (1 - 0.999 ** step)) + 1e-8)
    acc = lambda F, t: ((F @ params[0].T + params[1]).argmax(1) == t).mean()
    print(f"depth {a.depth} system {bool(system)} wd {a.wd}: train {acc(X, y):.3f} valid {acc(V, vy):.3f}")
    weight = params[0] / std
    np.savez(assistant.HEAD, weight=weight.astype("float16"), bias=(params[1] - weight @ mean).astype("float32"),
             depth=a.depth, labels=" ".join(labels), system=bool(system))


def evaluate(a):
    tsv = MAC / "tests" / "router" / f"{a.suite}.tsv"
    if a.suite == "test":
        want = (tsv.parent / "test.sha256").read_text().split()[0]
        assert hashlib.sha256(tsv.read_bytes().replace(b"\r\n", b"\n")).hexdigest() == want, "test.tsv changed"
    cases = [line.split("\t") for line in tsv.read_text("utf-8").splitlines()]
    planner.tool_for("what time is it")
    abstain, strict, merged, ms, misses = {"unsupported", "clarify"}, 0, 0, [], []
    for case in cases:
        gold, query = set(case[0].split("|")), case[-1]
        start = time.monotonic()
        got = planner.tool_for(query)
        ms.append((time.monotonic() - start) * 1000)
        strict += got in gold
        ok = got in gold or (got in abstain and bool(abstain & gold))
        merged += ok
        if not ok:
            misses.append(f"  {query!r}: wanted {case[0]}, got {got}")
    n = len(cases)
    print(f"== windows {a.suite} {assistant.MODEL_FILE.name}")
    print(f"strict {strict}/{n} ({100 * strict / n:.1f}%) | abstain-merged {merged}/{n} ({100 * merged / n:.1f}%) "
          f"| median {statistics.median(ms):.0f} ms p95 {sorted(ms)[int(.95 * n)]:.0f} ms")
    if a.suite == "dev":
        print("\n".join(misses))
    if a.min and 100 * merged / n < a.min:
        sys.exit(f"below the {a.min}% floor")


parser = argparse.ArgumentParser(description=__doc__)
sub = parser.add_subparsers(required=True)
t = sub.add_parser("train")
t.add_argument("--depth", type=int, default=19)
t.add_argument("--wd", type=float, default=0.01)
t.add_argument("--steps", type=int, default=400)
t.add_argument("--no-system", action="store_true")
t.set_defaults(run=train)
e = sub.add_parser("eval")
e.add_argument("suite", choices=["dev", "test", "fast"])
e.add_argument("--min", type=float, default=0)
e.set_defaults(run=evaluate)
args = parser.parse_args()
args.run(args)

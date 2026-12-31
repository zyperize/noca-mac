"""rows.txt -> train.jsonl / valid.jsonl. Adds light noise and drops anything too close to an eval prompt."""
import json, os, random, re, sys
from pathlib import Path
here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
import planner, rules
random.seed(int(os.environ.get("SEED", 7)))
NOISE = float(os.environ.get("NOISE", 0.5))
rows, label = [], None
for line in (here / "rows.txt").read_text().splitlines():
    if not line or line[0] == "#": continue
    if re.fullmatch(r"[a-z]+:", line): label = line[:-1]; continue
    rows.append((line, label))
# actions.txt: the same format, one block per action label plus hard negatives
for line in (here / "actions.txt").read_text().splitlines():
    if not line or line[0] == "#": continue
    if re.fullmatch(r"[a-z_]+:", line): label = line[:-1]; continue
    rows.append((line, label))
# a request the app can now do is no longer "unsupported"
NAMES = {arg: name for name, arg in planner.ACTIONS.items()}
rows = [(q, NAMES.get(rules.action(q), l) if l == "unsupported" else l) for q, l in rows]
norm = lambda s: re.sub(r"[^a-z0-9 ]", "", s.lower())
words = lambda s: set(norm(s).split())
bench = here.parent / "tests"
held = [l.split("\t")[-1] for f in ("router/dev.tsv", "router/test.tsv", "router/fast.tsv", "bench/dev.tsv", "bench/holdout.tsv",
                                                  "skills/dev.tsv", "skills/holdout.tsv")
        for l in (bench / f).read_text().splitlines()]
def close(q):
    w = words(q)
    return any(norm(q) == norm(h) or len(w & words(h)) / max(1, len(w | words(h))) >= 0.7 for h in held)
dropped = [q for q, _ in rows if close(q)]
rows = [r for r in dict.fromkeys(rows) if r[0] not in dropped]
def typo(s):
    if len(s) < 4: return s
    i = random.randrange(1, len(s) - 2); return random.choice([s[:i] + s[i+1] + s[i] + s[i+2:], s[:i] + s[i+1:]])
PRE = ["please ", "hey ", "can you ", "could you ", "um ", "ok so ", "yo ", "quick one, ", "uh can you "]
def noisy(q, l):
    k = random.random()
    if k < .35 and len(q) > 9: return typo(q.lower())
    if k < .7 and l not in ("clarify", "time", "chat", "display") and len(q) > 1: return random.choice(PRE) + q[0].lower() + q[1:]
    return random.choice([q.lower().replace("'", ""), q + "?" if l in ("web", "page", "chat", "calendar") else q + " please", q[0].upper() + q[1:] + "."])
random.shuffle(rows)
cut = int(len(rows) * .92)
train, valid = rows[:cut], rows[cut:]
train = list(dict.fromkeys(train + [(noisy(q, l), l) for q, l in train if random.random() < NOISE]))
train = [r for r in train if not close(r[0])]
random.shuffle(train)
for name, part in (("train", train), ("valid", valid)):
    with open(here / f"{name}.jsonl", "w") as f:
        for q, l in part:
            f.write(json.dumps({"messages": [{"role": "system", "content": planner.INSTRUCTIONS}, {"role": "user", "content": q}, {"role": "assistant", "content": l}]}) + "\n")
print(len(rows), "base rows,", len(dropped), "dropped as too close to eval:", dropped[:40])
print(len(train), "train", len(valid), "valid")

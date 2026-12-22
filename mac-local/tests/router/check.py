"""Fast checks for the planner's exact rules, blocks and page excerpting. Needs no model."""
import json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
import assistant, planner, worker
fake = {}
assistant.label_probs = lambda system, q: fake
assistant.generate = lambda *a, **k: "stub"
plan = lambda q: json.loads(planner.plan(q))["tool"]

fake = {"web": .9, "chat": .1}
for q, want in [("volume to 30", "skill"), ("open youtube", "site"), ("play lofi on youtube", "play"), ("order a pizza", "web"),
                ("delete everything", "unsupported"), ("buy it with my card", "unsupported"), ("weather in Rome", "web")]:
    assert plan(q) == want, (q, plan(q))
fake = {"unsupported": .95, "web": .05}
assert plan("order this and pay with my card") == "unsupported"
assert plan("get me an Uber home") == "unsupported"
fake = {"web": .45, "chat": .4, "files": .15}
assert plan("something odd entirely") == "clarify", "low confidence must ask, not guess"
fake = None  # a custom model has no classifier: patterns still catch the common cases
assert plan("set a timer for 10 minutes") == "unsupported"

page = "Intro. " + "filler text here. " * 2000 + "Refunds take thirty days. " + "more filler. " * 500
cut = worker.excerpt(page, "what does this page say about refunds")
assert "Refunds take thirty days" in cut and len(cut) <= 6500 and cut.startswith("Intro.")
page = "Intro. " + "many people have opinions. " * 900 + "It has three hearts. " + "many have more. " * 500
assert "three hearts" in worker.excerpt(page, "how many hearts does it have"), "rare words must outrank common ones"
assert worker.excerpt("short", "x") == "short"
print("planner rules, abstention and excerpt checks passed")

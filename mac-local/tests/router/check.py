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
for q, want in [("watch jynxzi stream", "https://www.twitch.tv/jynxzi"), ("pull up kai cenat on twitch", "https://www.twitch.tv/kaicenat"),
                ("watch xqc live on kick", "https://kick.com/xqc"), ("go ahead and open up glide.com", "https://glide.com")]:
    assert json.loads(planner.plan(q)) == {"tool": "site", "arg": want, "then": ""}, (q, planner.plan(q))
for q in ["watch mrbeast", "play despacito", "play some jazz"]:
    assert plan(q) == "play", (q, plan(q))
for q, want in [("play it", "unsupported"), ("make in FL Studio a medium level electronic music type of beat", "beat"), ("create a drum track with a techno kit", "beat")]:
    assert plan(q) == want, (q, plan(q))
assert plan("order this and pay with my card") == "unsupported"
assert plan("get me an Uber home") == "unsupported"
fake = {"web": .45, "chat": .4, "files": .15}
assert plan("something odd entirely") == "clarify", "low confidence must ask, not guess"
fake = None  # a custom model has no classifier: patterns still catch the common cases
assert plan("set a timer for 10 minutes") == "skill"
assert plan("call me a taxi on the phone") != "skill"

page = "Intro. " + "filler text here. " * 2000 + "Refunds take thirty days. " + "more filler. " * 500
cut = worker.excerpt(page, "what does this page say about refunds")
assert "Refunds take thirty days" in cut and len(cut) <= 6500 and cut.startswith("Intro.")
page = "Intro. " + "many people have opinions. " * 900 + "It has three hearts. " + "many have more. " * 500
assert "three hearts" in worker.excerpt(page, "how many hearts does it have"), "rare words must outrank common ones"
assert worker.excerpt("short", "x") == "short"
# instant rules: whole requests only, so talking about a setting never changes it
import datetime as dt
import rules
for q, want in [("turn the brightness down", "brightness down"), ("set a timer for an hour and a half", "timer 5400 | Timer"),
                ("10 min timer for pasta", "timer 600 | pasta"), ("remind me to send the report in 2 hours", "remind 7200 | send the report"),
                ("remind me to call mom", "remind 0 | call mom"), ("whats my battery at", "info battery"), ("open my downloads", "folder Downloads"),
                ("close tab", "key closetab"), ("turn of the wifi", "wifi off"), ("copy that", "key copy")]:
    assert rules.action(q) == want, (q, rules.action(q))
for q in ["how do timers work", "remind me to call mom on friday", "why is my battery draining", "best wifi router", "copy of the constitution",
          "close the deal with Sam", "save the whales", "what is dark mode", "crop the image", "the history of the volume knob"]:
    assert rules.action(q) == "", (q, rules.action(q))
now = dt.datetime(2026, 12, 31, 14, 0)
assert rules.reminder_arg("remind me at 5 to leave", now) == "remind 10800 | leave"
today = dt.date(2026, 12, 31)
for q, want in [("what's 15% of 80", "12"), ("18% tip on 50 split 2 ways", "Tip 9, total 59, 29.5 each"), ("3*(4+5)", "27"),
                ("72 f to c", "72 °F is 22.22 °C"), ("how many ounces in a pound", "1 lb is 16 oz"),
                ("how many days until march 3", "62 days until Wednesday, March 3, 2027"), ("what day is it in 10 days", "Sunday, January 10, 2027")]:
    got = rules.answer(q, today)
    assert got == want or (q.startswith("how many ounces") and "16" in got), (q, got)
for q in ["9**9**9", "555-0199", "2026", "what is 7-eleven", "10 things to do in Rome"]:
    assert rules.answer(q, today) in ("", "You can’t divide by zero."), (q, rules.answer(q, today))
assert plan("delete my downloads folder") == "unsupported"
print("planner rules, abstention and excerpt checks passed")

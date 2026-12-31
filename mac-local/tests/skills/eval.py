"""How many requests are answered instantly and correctly, with no model. eval.py dev|holdout [--show] [--root DIR]
`other` rows are look-alikes that must NOT trigger an instant action."""
import json, statistics, sys, time, types
from pathlib import Path
here = Path(__file__).resolve().parent
root = Path(sys.argv[sys.argv.index("--root") + 1]) if "--root" in sys.argv else here.parents[1]
sys.path.insert(0, str(root))
import assistant, planner

assistant.label_probs = lambda *a: {"chat": 1.0}
assistant.generate = lambda *a, **k: "stub"
WANT = {  # intent -> prefixes of "tool arg" that count as correct
    "volume_up": ["skill volume up"], "volume_down": ["skill volume down"], "volume_set": ["skill volume set"], "mute": ["skill volume mute"],
    "unmute": ["skill volume unmute"], "brightness_up": ["skill brightness up"], "brightness_down": ["skill brightness down"],
    "dark_mode_on": ["skill dark on", "skill dark toggle"], "screenshot": ["skill screenshot$"], "screenshot_to_clipboard": ["skill screenshot clipboard"],
    "lock_screen": ["skill lock"], "sleep_mac": ["skill sleep"], "wifi_on": ["skill wifi on"], "wifi_off": ["skill wifi off"],
    "battery_status": ["skill info battery"], "disk_space": ["skill info disk"], "ip_address": ["skill info ip"], "clipboard_read": ["skill info clipboard"],
    "media_playpause": ["skill media playpause"], "media_next": ["skill media next"], "media_previous": ["skill media previous"],
    "timer": ["skill timer"], "reminder": ["skill remind"], "new_tab": ["skill key newtab"], "close_tab": ["skill key closetab"],
    "reload_page": ["skill key reload"], "undo": ["skill key undo"], "copy": ["skill key copy"], "paste": ["skill key paste"], "save": ["skill key save"],
    "zoom_in": ["skill key zoomin"], "zoom_out": ["skill key zoomout"], "fullscreen": ["skill key fullscreen"], "window_left_half": ["skill window left"],
    "window_right_half": ["skill window right"], "window_maximize": ["skill window max"], "minimize_all": ["skill minimise"],
    "close_all_windows": ["skill close windows"], "quit_app": ["skill quit"], "hide_app": ["skill hide"],
    "open_folder": ["skill folder"], "calculate": ["calc"], "unit_convert": ["calc"], "date_math": ["calc"],
}


def run(q):
    plan = json.loads(planner.plan(q))
    return f"{plan['tool']} {plan['arg']}".strip()


def correct(intent, got):
    return any(got == w[:-1] if w.endswith("$") else got.startswith(w) for w in WANT[intent])


rows = [l.split("\t") for l in (here / f"{sys.argv[1]}.tsv").read_text().splitlines()]
hit = total = false = others = 0
misses, fires, us = [], [], []
for intent, q in rows:
    t = time.perf_counter(); got = run(q); us.append((time.perf_counter() - t) * 1e6)
    if intent == "other":
        others += 1
        if got.split()[0] in ("skill", "calc"):
            false += 1; fires.append((q, got))
    else:
        total += 1
        if correct(intent, got):
            hit += 1
        else:
            misses.append((intent, q, got))
print(f"{sys.argv[1]}: instant and correct {hit}/{total} ({100*hit/total:.1f}%) | wrong action on look-alikes {false}/{others} | median {statistics.median(us):.0f} us")
if "--show" in sys.argv:
    for m in misses: print("MISS", *m, sep="\t")
    for f in fires: print("FIRE", *f, sep="\t")

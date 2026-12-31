"""Build docs/report.html and docs/RESULTS.md from the recorded outputs in bench-results/. Rerun after any benchmark."""
import base64, html, json, statistics
from pathlib import Path
root = Path(__file__).resolve().parents[1]
results, screens = root / "bench-results", root / "docs" / "screens"
RUNS = [("before", "Before · 1.7B", "before-1.7b"), ("small", "After · 1.7B", "after-1.7b"), ("big", "After · 4B", "after-4b")]


def load(name):
    path = results / f"{name}.jsonl"
    rows = [json.loads(l) for l in path.read_text().splitlines()] if path.exists() else []
    return [r for r in rows if "q" in r], next((r["summary"] for r in rows if "summary" in r), None)


data = {key: load(name) for key, _, name in RUNS}
done = [(key, label) for key, label, _ in RUNS if data[key][1]]
chats = [(label, *load(name)) for label, name in (("Before · 1.7B", "chat-before-1.7b"), ("After · 1.7B", "chat-after-1.7b"), ("After · 4B", "chat-after-4b"))]
chats = [c for c in chats if c[2]]


def of(key, suite):
    return [r for r in data[key][0] if r["suite"] == suite]


def score(key, suite):
    s = data[key][1][suite]
    return s["correct"], s["n"]


def instant(key):
    rows = of(key, "skills/holdout")
    return sum(r["ms"] < 10 for r in rows), len(rows)


def web_median(key):
    ms = [r["ms"] for r in of(key, "router/test") if r["gold"] == "web"]
    return statistics.median(ms)


def bars(title, note, values, total=None, unit=""):
    """values: [(run key, label, number)]. One hue per model, grey for before."""
    top = total or max(v for _, _, v in values) or 1
    rows = "".join(
        f'<div class="row" title="{html.escape(label)}: {v:g}{f" of {total}" if total else unit}">'
        f'<span class="name">{html.escape(label)}</span><span class="track"><i class="{key}" style="width:{max(0.6, 100 * v / top):.2f}%"></i></span>'
        f'<span class="value">{v:,.0f}{f"<small> / {total}</small>" if total else unit}</span></div>' for key, label, v in values)
    return f'<figure><figcaption><b>{title}</b><span>{note}</span></figcaption>{rows}</figure>'


def image(name):
    path = screens / f"{name}.png"
    return f"data:image/png;base64,{base64.b64encode(path.read_bytes()).decode()}" if path.exists() else ""


def shot(name, caption):
    return (f'<figure class="shot"><picture><source srcset="{image(name + "-dark")}" media="(prefers-color-scheme: dark)">'
            f'<img src="{image(name + "-light")}" alt="{html.escape(caption)}"></picture><figcaption>{html.escape(caption)}</figcaption></figure>')


def table(head, rows):
    cell = lambda tag, cells: "<tr>" + "".join(f"<{tag}>{html.escape(str(c))}</{tag}>" for c in cells) + "</tr>"
    return f'<div class="scroll"><table>{cell("th", head)}{"".join(cell("td", r) for r in rows)}</table></div>'


lead_key = "small"
before_hit, n = score("before", "skills/holdout")
after_hit, _ = score(lead_key, "skills/holdout")
charts = [
    bars("Commands understood, unseen phrasing", "Blind set written by a separate agent. This half was never used to tune anything.",
         [(k, l, score(k, "skills/holdout")[0]) for k, l in done], total=n),
    bars("Wrong action on a look-alike request", "Lower is better. Sentences that use similar words but must not touch the Mac.",
         [(k, l, data[k][1]["skills/holdout"]["false_actions"]) for k, l in done], total=data["before"][1]["skills/holdout"]["others"]),
    bars("Your original 218-request test", "Routing accuracy. An action that used to be “unsupported” still counts as that here.",
         [(k, l, score(k, "router/test")[0]) for k, l in done], total=score("before", "router/test")[1]),
    bars("Answered with no model call", "Unseen commands that finished in under 10 ms.",
         [(k, l, instant(k)[0]) for k, l in done], total=instant("before")[1]),
    bars("Median time for a web request", "This Linux CPU. The old planner had the model rewrite each search first.",
         [(k, l, web_median(k)) for k, l in done], unit=" ms"),
]
if len(chats) > 1:
    charts.append(bars("Median time to a chat answer", "Eight questions, this Linux CPU. Lower is better.",
                       [({"Before · 1.7B": "before", "After · 1.7B": "small", "After · 4B": "big"}[label], label, s["chat"]["median_ms"] / 1000)
                        for label, _, s in chats], unit=" s"))

summary_rows = []
for k, label in done:
    s = data[k][1]
    summary_rows.append([label, f'{s["skills/dev"]["correct"]}/{s["skills/dev"]["n"]}', f'{s["skills/holdout"]["correct"]}/{s["skills/holdout"]["n"]}',
                         f'{s["router/test"]["correct"]}/{s["router/test"]["n"]}', s["skills/holdout"]["false_actions"],
                         f'{s["skills/holdout"]["median_ms"]:,.0f} ms', f'{web_median(k):,.0f} ms'])
SUMMARY_HEAD = ["Run", "Tuning half", "Unseen half", "Original test", "Wrong actions", "Median, commands", "Median, web"]

outputs = []
for k, label in done:
    for r in data[k][0]:
        outputs.append([label, r["suite"], r["q"], r["gold"], r["got"], "yes" if r["ok"] else "NO", round(r["ms"], 1)])
chat_rows = [[label, r["q"], r["got"], f'{r["ms"] / 1000:.1f} s'] for label, rows, _ in chats for r in rows]

false_now = [r["q"] + "  →  " + r["got"] for r in of(lead_key, "skills/holdout") if r["gold"] == "other" and not r["ok"]]
lost = [f'{r["q"]}  →  {r["got"]} (expected {r["gold"]})' for r in of(lead_key, "router/test")
        if not r["ok"] and any(b["q"] == r["q"] and b["ok"] for b in of("before", "router/test"))]
items = lambda xs: "<ul>" + "".join(f"<li>{html.escape(x)}</li>" for x in xs) + "</ul>"
FINDINGS = (root / "docs" / "findings.html").read_text() if (root / "docs" / "findings.html").exists() else ""

CSS = """
:root{--page:#f7f7f4;--ink:#1c1c1a;--soft:#62625c;--line:#e2e2dc;--card:#fff;--before:#a9a9a1;--small:#0f8c6e;--big:#5b57c7}
@media(prefers-color-scheme:dark){:root{--page:#141413;--ink:#ececea;--soft:#a3a39c;--line:#2e2e2b;--card:#1c1c1b;--before:#66665f;--small:#1f9e80;--big:#8a86e8}}
*{box-sizing:border-box}body{margin:0;background:var(--page);color:var(--ink);font:16px/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}
main{max-width:880px;margin:0 auto;padding:48px 20px 80px}h1{font-size:34px;line-height:1.15;letter-spacing:-.02em;margin:0 0 12px}
h2{font-size:21px;margin:48px 0 14px}p{max-width:66ch}.soft,figcaption span{color:var(--soft)}
figure{margin:0 0 30px}figcaption b{display:block}figcaption span{display:block;font-size:13.5px;margin-bottom:10px}
.row{display:grid;grid-template-columns:110px 1fr 84px;gap:12px;align-items:center;padding:3px 0;font-size:14px}
.track{height:14px}.track i{display:block;height:100%;border-radius:0 4px 4px 0}i.before{background:var(--before)}i.small{background:var(--small)}i.big{background:var(--big)}
.value{text-align:right;font-variant-numeric:tabular-nums}.value small{color:var(--soft)}
.pair{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:18px}.shot img{width:100%;border:1px solid var(--line);border-radius:10px;display:block}
.shot figcaption{font-size:13px;color:var(--soft);margin-top:6px}
.scroll{overflow:auto;max-height:520px;border:1px solid var(--line);border-radius:10px;background:var(--card)}
table{border-collapse:collapse;width:100%;font-size:13px}th,td{text-align:left;padding:7px 10px;border-bottom:1px solid var(--line);vertical-align:top}
th{position:sticky;top:0;background:var(--card);font-weight:600}details{margin:14px 0}summary{cursor:pointer}
"""
page = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>NOCA Mac benchmark report</title>
<meta name="claude:search" content="Benchmark report for the NOCA Mac voice assistant: before and after accuracy, speed, screenshots of the redesign and every recorded model output. Bar charts and tables comparing Qwen3 1.7B and 4B.">
<style>{CSS}</style></head><body><main>
<h1>NOCA now understands {after_hit} of {n} unseen commands. It understood {before_hit}.</h1>
<p class="soft">Same requests, same 1.7B model, before and after this round of work. Accuracy carries over to a Mac; the timings are from a 4-CPU Linux machine and only compare runs with each other.</p>
{FINDINGS}
<h2>Results</h2>{"".join(charts)}{table(SUMMARY_HEAD, summary_rows)}
<h2>The new look</h2><p class="soft">Rendered by the app’s own views on a Mac in CI. The conversation shown is sample text, not a live run.</p>
<div class="pair">{shot("before-home", "Before")}{shot("after-home", "After")}{shot("after-chat", "Replies show how long they took")}{shot("after-quickbar", "Quick bar on ⌃⌥Space")}</div>
<h2>Where it still goes wrong</h2><p>Wrong actions on look-alikes, 1.7B:</p>{items(false_now) or "<p>None.</p>"}
<p>Requests the old version routed correctly and the new 1.7B version does not (some are answers that are now exact and only score as different):</p>{items(lost)}
<h2>Every output</h2>
<details><summary>{len(outputs):,} routing outputs</summary>{table(["Run", "Set", "Request", "Expected", "Got", "Correct", "ms"], outputs)}</details>
<details><summary>{len(chat_rows)} chat answers</summary>{table(["Run", "Question", "Answer", "Time"], chat_rows)}</details>
</main></body></html>"""
(root / "docs" / "report.html").write_text(page)

md = ["# Benchmark results", "", "Built by `docs/make_report.py` from `bench-results/`. Timings are from a 4-CPU Linux machine, not a Mac.", "",
      "| " + " | ".join(SUMMARY_HEAD) + " |", "|" + "---|" * len(SUMMARY_HEAD)]
md += ["| " + " | ".join(str(c) for c in r) + " |" for r in summary_rows]
(root / "docs" / "RESULTS.md").write_text("\n".join(md) + "\n")
print("\n".join(md))

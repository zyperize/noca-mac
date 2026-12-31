"""Instant answers: no model, no network. Every pattern must match the WHOLE request, so a question
about volume, timers or Wi-Fi never turns into an action on the Mac."""
import ast
import datetime as dt
import math
import operator
import re

FILLER = (r"(?:(?:hey|yo|hi|ok|okay|so|um+|uh+|er+|bro|dude|man|noca|please|pls|plz|just|now|quick(?:ly)?|real quick|quick one|"
          r"can you|can u|could you|could u|would you|will you|i need you to|i need to|i want you to|i want to|i'd like to|"
          r"go ahead and|let's|lets|gimme|give me)\b[,\s]*)")


CONTRACTIONS = {"whats": "what is", "what's": "what is", "hows": "how is", "how's": "how is", "im": "i'm", "nxt": "next"}
# Words worth repairing when one letter is off. Short words are left alone: "crop" is not "copy".
VOCAB = ("volume brightness screenshot screen clipboard previous battery address downloads documents desktop applications "
         "window windows fullscreen minimize minimise maximize paste close reload refresh remind reminder timer "
         "adress quieter louder dimmer brighter unmute").split()
KEEP = set("closed closes closer widow winds reminds timers pasta past reminded volumes screens downloaded dinner timed minimum maximum".split())


def near(a, b):
    """One insertion, deletion, substitution or swap apart."""
    if abs(len(a) - len(b)) > 1:
        return False
    i = 0
    while i < min(len(a), len(b)) and a[i] == b[i]:
        i += 1
    return (a[i + 1:] == b[i:] or a[i:] == b[i + 1:] or a[i + 1:] == b[i + 1:]
            or (a[i:i + 2] == b[i:i + 2][::-1] and a[i + 2:] == b[i + 2:]))


def repair(word):
    low = word.lower()
    if low in CONTRACTIONS:
        return CONTRACTIONS[low]
    if len(low) < 5 or low in VOCAB or low in KEEP or not low.isalpha():
        return word
    return next((v for v in VOCAB if v != "adress" and near(low, v)), word)


def normalize(q):
    q = re.sub(r"\s+", " ", q.replace("’", "'")).strip().strip(" .?!,")
    q = re.sub(r"\b(?:what's|whats|how's|hows)\b", lambda m: m.group(0)[:-1].rstrip("'") + " is", q, flags=re.I)
    q = re.sub(r"^" + FILLER + r"+", "", q, flags=re.I)
    q = re.sub(r"(?:[,\s]+(?:please|pls|plz|for me|thanks|thank you|thx|now|real quick|rn|bro))+$", "", q, flags=re.I)
    return q.strip(" .?!,")


MAC = r"(?:(?:the|my|this) )?(?:mac(?:book)?|computer|laptop|machine|pc)"
SCREEN = r"(?:(?:the|my|this) )?(?:screen|display)"
IT = r"(?:(?:the|my|this) )?"
WINDOW = r"(?:(?:the |this |my |current |active )*window|this|it)"

# Fixed commands: (argument for the app, pattern over the normalized lower-case request).
FIXED = [
    ("volume up", r"(?:(?:bump|push) (?:up )?(?:the )?(?:volume|sound|audio)(?: up)?|turn (?:it|the volume|the sound) up|turn up (?:the )?(?:volume|sound)|(?:volume|sound) up|louder|make it louder|increase (?:the )?volume|raise (?:the )?volume|crank (?:it|the volume)(?: up)?)(?: a (?:bit|little|notch))?"),
    ("volume down", r"(?:turn (?:that|this) down|soften (?:the )?(?:volume|sound|audio)|turn (?:it|the volume|the sound) down|turn down (?:the )?(?:volume|sound)|(?:volume|sound) down|quieter|make it quieter|lower (?:the )?volume|decrease (?:the )?volume|reduce (?:the )?volume)(?: a (?:bit|little|notch))?"),
    ("brightness up", r"(?:(?:bump|push) (?:up )?(?:the )?(?:brightness|backlight)(?: up)?|turn up (?:the )?(?:screen )?brightness|turn (?:the )?(?:screen )?brightness up|(?:screen )?brightness up|increase (?:the )?(?:screen )?brightness|raise (?:the )?(?:screen )?brightness|brighter|(?:make )?" + SCREEN + r" brighter|make it brighter|brighten " + SCREEN + r")(?: a (?:bit|little))?"),
    ("brightness down", r"(?:turn down (?:the )?(?:screen )?brightness|turn (?:the )?(?:screen )?brightness down(?: a notch)?|(?:screen )?brightness down|decrease (?:the )?(?:screen )?brightness|lower (?:the )?(?:screen )?brightness|reduce (?:the )?(?:screen )?brightness|dimmer|(?:make )?" + SCREEN + r" dimmer|make it dimmer|dim " + SCREEN + r")(?: a (?:bit|little))?"),
    ("screenshot clipboard", r"(?:(?:take|grab|capture|snap) (?:a )?)?(?:screenshot|screen ?shot|screen capture|screen) (?:(?:and )?(?:copy (?:it )?)?(?:to|into|onto) (?:the |my )?clipboard)|copy (?:a )?screenshot(?: to (?:the |my )?clipboard)?"),
    ("sleep", r"(?:go to sleep|sleep(?: " + MAC + r")?|put " + MAC + r" (?:to sleep|in sleep mode)|send " + MAC + r" to sleep|" + MAC + r" sleep)"),
    ("wifi on", r"(?:(?:enable|reconnect) (?:my )?(?:airport )?wi-?fi(?: radio)?|(?:turn|switch) on " + IT + r"wi-?fi|(?:turn|switch) " + IT + r"wi-?fi (?:back )?on|enable " + IT + r"wi-?fi|wi-?fi (?:back )?on|reconnect " + IT + r"wi-?fi)"),
    ("wifi off", r"(?:turn of (?:the |my )?wi-?fi|(?:turn|switch) off " + IT + r"wi-?fi|(?:turn|switch) " + IT + r"wi-?fi off|disable " + IT + r"wi-?fi|wi-?fi off|kill " + IT + r"wi-?fi)"),
    ("info battery", r"(?:(?:what is )?(?:my |the )?battery(?: (?:level|percentage|percent|status|life))?(?: (?:left|at|remaining))?|how much (?:battery|charge)(?: (?:do i have|is))?(?: left| remaining)?|how(?:'s| is) (?:my |the )battery|check (?:my |the )?battery(?: level| status)?|am i charging|is (?:my |the )?(?:laptop|mac(?:book)?) charging)"),
    ("info disk", r"(?:(?:can you )?(?:tell me )?how many (?:gigs|gb|gigabytes) (?:are |do i have )?(?:free|left)|free (?:disk|storage) (?:space )?(?:remaining|left)|how much (?:(?:free )?(?:disk|storage|hard drive|ssd) )?(?:space|storage)(?: (?:do i have|is))?(?: left| free| remaining| available)?(?: on " + MAC + r")?|(?:what(?:'s| is) )?(?:my )?(?:free |available )?(?:disk|storage) (?:space|left|usage|status)|check (?:my |the )?(?:disk space|storage))"),
    ("info ip", r"(?:what is |i need )?(?:my )?(?:local )?ip(?: add?ress)?|(?:show|check|get)(?: me)? (?:my )?(?:local )?ip(?: address)?"),
    ("info clipboard", r"(?:(?:tell me )?what is (?:on|in) (?:my |the )?clipboard|(?:read|show)(?: me)? (?:my |the )?clipboard(?: contents)?|(?:tell me )?what (?:did i|i) (?:just )?cop(?:y|ied)|read (?:back )?what i copied)"),
    ("media playpause", r"(?:(?:hit )?play ?/?pause|unpause (?:it|that)|(?:pause|resume|unpause)(?: (?:the |my )?(?:music|song|track|playback|spotify|audio))?|play/?pause|stop (?:the |my )?(?:music|song|playback)|play (?:the |my )?music again|resume playing)"),
    ("media next", r"(?:next (?:song|track)|skip(?: (?:this |the )?(?:song|track|one))?|skip (?:to (?:the )?next)(?: song| track)?|play (?:the )?next (?:song|track|one)|skip it)"),
    ("media previous", r"(?:previous track|(?:previous|last) (?:song|track)|play (?:the )?(?:previous|last) (?:song|track)|go back (?:a|one) (?:song|track))"),
    ("key newtab", r"(?:(?:i need|give me) (?:a )?(?:new|fresh|blank) tab|(?:open |make )?(?:a )?new tab|open another tab)"),
    ("key closetab", r"(?:close|shut|kill) (?:(?:this|the|current|that|my|browser) )*tab(?: i'm on)?"),
    ("key reload", r"(?:reload|refresh)(?: (?:(?:this|the|current) )?(?:page|tab|site|website))?"),
    ("key undo", r"(?:(?:undo|revert)(?: (?:that|this|it|(?:the|my) last (?:thing|change|action)))?|control z(?: that)?|command z)"),
    ("key redo", r"redo(?: (?:that|this|it))?"),
    ("key copy", r"(?:copy(?: (?:that|this|it|the selection|selection|selected text))?|command c)"),
    ("key paste", r"(?:paste(?: (?:that|this|it|the clipboard))?(?: (?:here|in))?|command v)"),
    ("key selectall", r"select (?:all|everything)"),
    ("key save", r"(?:save|command s|save (?:this|that|it|the (?:file|document|doc))|hit save|press save)"),
    ("key zoomin", r"(?:magnify (?:this|the page)|make (?:the )?text bigger(?: on this page)?|zoom in(?: a (?:bit|little))?|make (?:the )?text (?:bigger|larger))"),
    ("key zoomout", r"(?:shrink (?:the )?(?:view|page)|make (?:the )?page smaller|zoom out(?: a (?:bit|little))?|make (?:the )?text smaller)"),
    ("key fullscreen", r"(?:full[ -]?screen (?:this|the)(?: window)?|(?:go|enter|toggle|exit|leave) full ?screen(?: mode)?|full ?screen(?: mode)?|make (?:this|it|the window) full ?screen)"),
    ("window left", r"(?:(?:snap|move|put|tile|dock|send) " + WINDOW + r" (?:to |on |onto )?(?:the )?left(?: (?:half|side))?(?: of " + SCREEN + r")?|(?:window )?left half|tile left|snap left)"),
    ("window right", r"(?:(?:snap|move|put|tile|dock|send) " + WINDOW + r" (?:to |on |onto )?(?:the )?right(?: (?:half|side))?(?: of " + SCREEN + r")?|(?:window )?right half|tile right|snap right)"),
    ("window max", r"(?:maximi[sz]e(?: " + WINDOW + r")?|make " + WINDOW + r" (?:fill " + SCREEN + r"|bigger|as big as possible)|fill " + SCREEN + r" with " + WINDOW + r")"),
    ("minimise", r"(?:minimi[sz]e|hide|shrink) (?:everything|(?:all|every)(?: (?:of )?(?:my |the )?(?:windows?|apps))?)(?: (?:down )?to (?:the )?dock)?|show (?:me )?(?:the |my )?desktop|clear (?:my |the )?(?:screen|desktop view)"),
    ("lock", r"lock(?: up)?(?: " + MAC + r"| " + SCREEN + r")?"),
]
FIXED = [(arg, re.compile(p)) for arg, p in FIXED]

FOLDERS = {"downloads": "Downloads", "download": "Downloads", "documents": "Documents", "desktop": "Desktop",
           "applications": "Applications", "apps": "Applications", "pictures": "Pictures", "photos folder": "Pictures",
           "movies": "Movies", "music folder": "Music", "home": "~"}
UNITS = {"s": 1, "sec": 1, "secs": 1, "second": 1, "seconds": 1, "m": 60, "min": 60, "mins": 60, "minute": 60, "minutes": 60,
         "h": 3600, "hr": 3600, "hrs": 3600, "hour": 3600, "hours": 3600, "day": 86400, "days": 86400}
WORDS = {"a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
         "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty five": 45, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90}
NUM = r"(\d+(?:\.\d+)?|" + "|".join(sorted(map(re.escape, WORDS), key=len, reverse=True)) + r")"
UNIT = r"(seconds?|secs?|minutes?|mins?|hours?|hrs?|days?|[smh])\b"
DURATION = NUM + r"[ -]?" + UNIT + r"(?:(?: and| ,)? " + NUM + r" ?" + UNIT + r")?"


def seconds(m, start):
    total = 0
    for n, u in ((m.group(start), m.group(start + 1)), (m.group(start + 2), m.group(start + 3))):
        if n:
            total += float(WORDS.get(n, n)) * UNITS[u]
    return int(total)


def half(low):
    return low.replace("half an hour", "30 minutes").replace("an hour and a half", "90 minutes")


def timer_arg(q):
    """'timer <seconds> | label' for timers and countdowns."""
    low = half(q.lower())
    tail = r"(?: (?:for|to|called|named) (.{1,60}?))?"
    patterns = [r"(?:set|start|make|create|add)(?: me)?(?: up)? (?:a |an )?" + DURATION + r" (?:timer|countdown)" + tail,
                r"(?:(?:set|start|make|create|add)(?: me)?(?: up)? )?(?:a |an )?(?:timer|countdown) (?:for |of )?" + DURATION + tail,
                DURATION + r" (?:timer|countdown)" + tail]
    for p in patterns:
        m = re.fullmatch(p, low)
        if m:
            s, label = seconds(m, 1), (m.group(5) or "Timer").strip()
            return f"timer {s} | {label}" if 0 < s <= 7 * 86400 else ""
    return ""


def clock(text, now):
    """Seconds from now until '5', '5:30pm', 'noon', 'tomorrow at 9'. None if not a time."""
    day = 0
    if text.startswith("tomorrow"):
        day, text = 1, text[8:].strip()
    elif text.endswith("tomorrow"):
        day, text = 1, text[:-8].strip()
    text = re.sub(r"^(?:at )", "", text)
    if not text and day:
        text = "9am"
    text = {"noon": "12pm", "midnight": "12am", "tonight": "8pm"}.get(text, text)
    m = re.fullmatch(r"(\d{1,2})(?::(\d\d))? ?(am|pm|a\.m|p\.m)?", text)
    if not m:
        return None
    hour, minute, half_day = int(m.group(1)), int(m.group(2) or 0), (m.group(3) or "")[:1]
    if hour > 23 or minute > 59 or (half_day and not 1 <= hour <= 12):
        return None
    hours = [hour % 12 + (12 if half_day == "p" else 0)] if half_day else ([hour, hour + 12] if 1 <= hour < 12 else [hour])
    times = [now.replace(hour=h, minute=minute, second=0, microsecond=0) + dt.timedelta(days=day) for h in hours]
    if not day and all(t <= now for t in times):
        times = [t + dt.timedelta(days=1) for t in times[:1]]
    return int((min(t for t in times if t > now) - now).total_seconds())


def reminder_arg(q, now=None):
    """'remind <seconds, 0 = no alert> | text'."""
    now = now or dt.datetime.now()
    low = half(q.lower())
    when = r"(?:at (?:\d{1,2}(?::\d\d)? ?(?:am|pm)?|noon|midnight)(?: tomorrow)?|tomorrow(?: at (?:\d{1,2}(?::\d\d)? ?(?:am|pm)?|noon))?|tonight)"
    lead = r"(?:remind me|(?:set|add|create|make)(?: me)? (?:a )?reminder)"
    m = re.fullmatch(lead + r" in " + DURATION + r" (?:to |that |about )?(.{2,120})", low)
    if m:
        return f"remind {seconds(m, 1)} | {q[-len(m.group(5)):].strip()}" if len(low) == len(q) else f"remind {seconds(m, 1)} | {m.group(5)}"
    m = re.fullmatch(lead + r" (?:to |that |about )?(.{2,120}?) in " + DURATION, low)
    if m:
        return f"remind {seconds(m, 2)} | {m.group(1).strip()}"
    m = re.fullmatch(lead + r" (" + when + r") (?:to |that |about )(.{2,120})", low)
    if m:
        s = clock(m.group(1).removeprefix("at "), now)
        return f"remind {s} | {m.group(2).strip()}" if s else ""
    m = re.fullmatch(lead + r" (?:to |that |about |for )(.{2,120}?) (" + when + r")", low)
    if m:
        s = clock(m.group(2).removeprefix("at "), now)
        return f"remind {s} | {m.group(1).strip()}" if s else ""
    m = re.fullmatch(lead + r" (?:to |that |about )(.{2,120})", low)
    # A time we could not read ("on friday", "when I get home") must not be silently dropped.
    if m and not re.search(r"\b(?:at|on|in|next|when|every|before|after)\b", m.group(1)):
        return f"remind 0 | {m.group(1).strip()}"
    return ""


def action(q):
    """The argument for an instant Mac action, or ''."""
    q = normalize(q)
    low = " ".join(repair(w) for w in q.lower().split())
    for arg, pattern in FIXED:
        if pattern.fullmatch(low):
            return arg
    m = re.fullmatch(r"(?:open|show(?: me)?|go to|take me to|reveal) (?:(?:the|my) )?([a-z ]+?)(?: folder| directory)?", low)
    if m and m.group(1) in FOLDERS and (low.endswith(("folder", "directory")) or m.group(1) in ("downloads", "documents", "desktop", "applications")):
        return "folder " + FOLDERS[m.group(1)]
    return timer_arg(q) or reminder_arg(q)


# ---------------------------------------------------------------- exact answers

OPS = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul, ast.Div: operator.truediv,
       ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod, ast.Pow: operator.pow, ast.USub: operator.neg, ast.UAdd: operator.pos}


def evaluate(expr):
    """Arithmetic only, with bounded size so '9**9**9' cannot hang the worker."""
    def walk(n):
        if isinstance(n, ast.Constant) and type(n.value) in (int, float):
            return n.value
        if isinstance(n, ast.UnaryOp) and type(n.op) in OPS:
            return OPS[type(n.op)](walk(n.operand))
        if isinstance(n, ast.BinOp) and type(n.op) in OPS:
            left, right = walk(n.left), walk(n.right)
            if isinstance(n.op, ast.Pow) and (abs(left) > 1e6 or abs(right) > 100):
                raise ValueError("too large")
            value = OPS[type(n.op)](left, right)
            if abs(value) > 1e18:
                raise ValueError("too large")
            return value
        if isinstance(n, ast.Call) and isinstance(n.func, ast.Name) and n.func.id == "sqrt" and len(n.args) == 1:
            return math.sqrt(walk(n.args[0]))
        raise ValueError("not arithmetic")
    return walk(ast.parse(expr, mode="eval").body)


def number(x):
    x = round(x, 6)
    if x == int(x):
        return f"{int(x):,}"
    return f"{x:,.4f}".rstrip("0").rstrip(".") if abs(x) >= 0.01 else f"{x:.6g}"


def math_answer(low):
    expr = re.sub(r"^(?:what(?: is| does)?|how much is|calculate|compute|work out|solve)\s+", "", low)
    expr = re.sub(r"\s*(?:=|equals?)$", "", expr).replace(",", "").replace("$", "").replace("€", "").replace("£", "")
    expr = re.sub(r"^divide (\S+) by (\S+)$", r"\1/\2", expr)
    expr = re.sub(r"^split (\S+?)(?: dollars| bucks)? (\d+) ways$", r"\1/\2", expr)
    m = re.fullmatch(r"(?:a )?(\d+(?:\.\d+)?) ?(?:%|percent) tip (?:on|for) (\d+(?:\.\d+)?)(?: (?:split|divided) (?:between |by |among )?(\d+)(?: people| ways)?)?", expr)
    if not m:
        m2 = re.fullmatch(r"(?:the )?tip (?:on|for) (\d+(?:\.\d+)?) at (\d+(?:\.\d+)?) ?(?:%|percent)", expr)
        if m2:
            expr, m = expr, re.fullmatch(r"(.+?)\|(.+?)\|()", f"{m2.group(2)}|{m2.group(1)}|")
    if m:
        rate, bill, people = float(m.group(1)), float(m.group(2)), int(m.group(3) or 1)
        tip = bill * rate / 100
        each = f", {number(round((bill + tip) / people, 2))} each" if people > 1 else ""
        return f"Tip {number(round(tip, 2))}, total {number(round(bill + tip, 2))}{each}"
    expr = re.sub(r"(\d+(?:\.\d+)?) ?(?:%|percent) off (\d+(?:\.\d+)?)", r"(\2*(1-\1/100))", expr)
    expr = re.sub(r"(\d+(?:\.\d+)?) ?(?:%|percent) of ", r"\1/100*", expr)
    for word, sign in ((r"\bplus\b", "+"), (r"\bminus\b", "-"), (r"\btimes\b", "*"), (r"\bmultiplied by\b", "*"),
                       (r"\bdivided by\b", "/"), (r"\bover\b", "/"), (r"\bto the power of\b", "**"), (r"\bsquared\b", "**2"),
                       (r"\bcubed\b", "**3"), (r"(?<=\d) ?x ?(?=\d)", "*"), ("×", "*"), ("÷", "/"), (r"\^", "**")):
        expr = re.sub(word, sign, expr)
    expr = re.sub(r"(?:the )?square root of (\d+(?:\.\d+)?)", r"sqrt(\1)", expr)
    if not re.fullmatch(r"(?:sqrt|[\d\s.+\-*/%()])+", expr) or not re.search(r"sqrt|[\d)]\s*[+\-*/%]", expr):
        return ""
    if re.fullmatch(r"\d+-\d+(?:-\d+)*", expr):  # phone numbers, scores, ranges
        return ""
    try:
        return f"{number(evaluate(expr.strip()))}"
    except ZeroDivisionError:
        return "You can’t divide by zero."
    except (ValueError, SyntaxError, TypeError, OverflowError):
        return ""


# unit -> (kind, size in the base unit)
MEASURES = {}
for kind, table in {
    "length": {"mm millimeter millimetre": .001, "cm centimeter centimetre": .01, "m meter metre": 1, "km kilometer kilometre": 1000,
               "inch inches in": .0254, "ft foot feet": .3048, "yd yard": .9144, "mi mile": 1609.344},
    "weight": {"mg milligram": .001, "g gram": 1, "kg kilo kilogram": 1000, "oz ounce": 28.349523125, "lb lbs pound": 453.59237, "stone": 6350.29318},
    "volume": {"ml milliliter millilitre": 1, "l liter litre": 1000, "cup": 236.5882365, "pint": 473.176473, "gallon gal": 3785.411784,
               "tbsp tablespoon": 14.78676478125, "tsp teaspoon": 4.92892159375},
    "speed": {"mph": .44704, "kph kmh km/h": 1 / 3.6, "knot": .514444, "m/s": 1},
    "data": {"kb": 1e3, "mb megabyte": 1e6, "gb gigabyte": 1e9, "tb terabyte": 1e12},
    "time": {"second sec": 1, "minute min": 60, "hour hr": 3600, "day": 86400, "week": 604800},
}.items():
    for names, size in table.items():
        for name in names.split():
            MEASURES[name] = MEASURES[name + "s"] = (kind, size, names.split()[0])
TEMPS = {"c": "C", "celsius": "C", "centigrade": "C", "f": "F", "fahrenheit": "F", "k": "K", "kelvin": "K"}


def convert_answer(low):
    low = re.sub(r"^(?:what is|convert|how much is|change|turn)\s+", "", low).replace(",", "")
    low = re.sub(r"\bdegrees? |°", "", low)
    m = re.fullmatch(r"(-?\d+(?:\.\d+)?) ?([a-z/]+) (?:to|in|into|as) ([a-z/]+)", low)
    if m:
        value, a, b = float(m.group(1)), m.group(2), m.group(3)
    else:
        m = re.fullmatch(r"how many ([a-z/]+) (?:are |is )?(?:there )?(?:in )?(a|an|one|-?\d+(?:\.\d+)?) ?([a-z/]+)", low)
        if not m:
            return ""
        b, a = m.group(1), m.group(3)
        value = 1.0 if m.group(2) in ("a", "an", "one") else float(m.group(2))
    if a in TEMPS and b in TEMPS:
        a, b = TEMPS[a], TEMPS[b]
        c = value if a == "C" else (value - 32) * 5 / 9 if a == "F" else value - 273.15
        out = c if b == "C" else c * 9 / 5 + 32 if b == "F" else c + 273.15
        return f"{number(value)} °{a} is {number(round(out, 2))} °{b}"
    if a in MEASURES and b in MEASURES and MEASURES[a][0] == MEASURES[b][0]:
        out = value * MEASURES[a][1] / MEASURES[b][1]
        return f"{number(value)} {a} is {number(round(out, 2) if abs(out) >= 1 else out)} {b}"
    return ""


MONTHS = "january february march april may june july august september october november december".split()
HOLIDAYS = {"christmas": (12, 25), "christmas day": (12, 25), "new year": (1, 1), "new years": (1, 1), "new year's": (1, 1),
            "new year's eve": (12, 31), "halloween": (10, 31), "valentines day": (2, 14), "valentine's day": (2, 14)}
DAYS = "monday tuesday wednesday thursday friday saturday sunday".split()


def date_of(text, today):
    text = re.sub(r"(\d)(?:st|nd|rd|th)\b", r"\1", text.strip()).replace(" of ", " ")
    if text in HOLIDAYS:
        month, day, year = *HOLIDAYS[text], None
    else:
        m = re.fullmatch(r"([a-z]+) (\d{1,2})(?:,? (\d{4}))?", text) or None
        if m:
            name, day, year = m.group(1), int(m.group(2)), m.group(3)
        else:
            m = re.fullmatch(r"(\d{1,2}) ([a-z]+)(?:,? (\d{4}))?", text)
            if not m:
                return None
            day, name, year = int(m.group(1)), m.group(2), m.group(3)
        month = next((i + 1 for i, full in enumerate(MONTHS) if full == name or (len(name) >= 3 and full.startswith(name))), None)
        if not month:
            return None
    try:
        date = dt.date(int(year or today.year), month, day)
        if not year and date < today:
            date = date.replace(year=today.year + 1)
        return date
    except ValueError:
        return None


def date_answer(low, today=None):
    today = today or dt.date.today()
    show = lambda d: f"{d:%A}, {d:%B} {d.day}, {d.year}"
    m = re.fullmatch(r"how (?:many (days|weeks)|long)(?: are there| is it)?(?: left)? (?:until|till|til|to|before) (.+)", low)
    if m:
        d = date_of(m.group(2), today)
        if d:
            n = (d - today).days
            if m.group(1) == "weeks":
                return f"{n // 7} weeks and {n % 7} days until {show(d)}"
            return f"{n} day{'' if n == 1 else 's'} until {show(d)}"
    m = (re.fullmatch(r"(?:what (?:day|date) (?:is it|is|will it be)|what is the date) (?:in )?(\d+) (day|week)s?(?: from (?:now|today))?", low)
         or re.fullmatch(r"(?:what is )?(?:the date )?(\d+) (day|week)s? from (?:now|today)", low))
    if m and int(m.group(1)) <= 100000:
        return show(today + dt.timedelta(days=int(m.group(1)) * (7 if m.group(2) == "week" else 1)))
    m = re.fullmatch(r"what day (?:of the week )?(?:is|was|will) (.+?)(?: be| fall on)?", low)
    if m:
        d = date_of(m.group(1), today)
        if d:
            return f"{show(d)}"
    m = re.fullmatch(r"(?:what is the date|what date is) (?:on )?(next |this )?(" + "|".join(DAYS) + r")(?: (?:on|fall on))?", low)
    if m:
        ahead = (DAYS.index(m.group(2)) - today.weekday()) % 7 or 7
        return show(today + dt.timedelta(days=ahead))
    return ""


def answer(q, today=None):
    """An exact answer computed here, or ''."""
    low = normalize(q).lower()
    if len(low) > 120:
        return ""
    return math_answer(low) or convert_answer(low) or date_answer(low, today)


def search_query(q):
    """The request without the politeness: what a search box wants. Replaces a model rewrite."""
    out = normalize(q)
    out = re.sub(r"^(?:(?:find|search(?: the web| online| google)?(?: for)?|look(?: |-)?up|look for|google|research|show|tell|check)(?: me| us)?(?: (?:some|a few))?"
                 r"|i(?:'m| am) looking for|i need|where can i (?:find|get|buy))\s+", "", out, flags=re.I)
    return out.strip(" .?!,") or q.strip()

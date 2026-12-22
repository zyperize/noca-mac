"""One request in, one reply out. No UI here, so tests can drive it."""
import json
import os
import re
import time
import unicodedata
import urllib.parse
import webbrowser
from pathlib import Path

import planner
import worker

import files as file_guard
import skills
import web

PRIVATE = re.compile(r"(\b(my|our|passwords?|credentials?|secret|token|clipboard|emails?|messages?|inbox|contacts?|files?|folders?|"
                     r"documents?|downloads?|desktop|local|calendar|notes|passport|account|api key|private|ssn)\b|@|[A-Za-z]:\\|\d{7,})", re.I)
UNSUPPORTED = ("I can’t do that one. I don’t control timers, reminders, calls, media or device settings, and I never pay, "
               "buy, send or delete for you. To read about it instead, say “search for …”.")
NOT_PORTED = {"message": "Text message drafts are not supported on Windows.",
              "text": "Text messages are not supported on Windows.",
              "calendar": "Reading your calendar is not supported on Windows yet.",
              "tabs": "Listing or reading your browser tabs is not supported on Windows yet."}
ORDER_NOTE = " I stop before paying: choose items and enter your address and card yourself."


def showable(detail):
    """Can a yes/no dialog show all of this? Only characters that draw something (plus space and newline),
    counted at their on-screen width, and short enough that nothing scrolls out of sight."""
    blank = "\u115f\u1160\u2800\u3164\uffa0"  # letters and symbols that draw nothing
    if any(c not in " \n" and (unicodedata.category(c)[0] not in "LNPS" or c in blank) for c in detail):
        return False
    width = lambda line: sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in line)
    return sum(width(line) // 40 + 1 for line in detail.split("\n")) <= 30


def normalize(text):
    """Typed shortcuts, as in the Mac app's Commands.normalize."""
    line = re.sub(r"^(?:(?:hey|can you|can u|could you|would you|please|pls)\s+)+", "", text.strip(), flags=re.I)
    for prefix, command in (("find files named ", "search | "), ("find files containing ", "search | "),
                            ("find file ", "search | "), ("find files ", "search | "), ("search files for ", "search | "),
                            ("read file ", "read | "), ("show in explorer ", "reveal | "), ("summarize file ", "summarize | "),
                            ("search the web for ", "web | "), ("search google for ", "web | "), ("search for ", "web | "),
                            ("google search ", "web | "), ("open app ", "app | ")):
        if line.lower().startswith(prefix):
            return command + line[len(prefix):]
    if re.fullmatch(r"(?:summari[sz]e|read) (?:this|the|that) (?:web )?(?:page|site)[.!]?", line, re.I):
        return "page | Summarize this page."
    return line


class Core:
    def __init__(self, confirm, state_dir, opener=None):
        self.confirm = confirm  # (title, detail) -> bool
        self.settings = Path(state_dir) / "settings.json"
        try:
            saved = json.loads(self.settings.read_text("utf-8"))["folders"]
        except (OSError, ValueError, KeyError, TypeError):
            saved = []
        self.files = file_guard.Files(saved)
        self.open_url = opener or webbrowser.open
        self.hits, self.page_url, self.remote = [], None, False

    def add_folder(self, folder):
        self.files.add(folder)
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        self.settings.write_text(json.dumps({"folders": [str(r) for r in self.files.roots]}), "utf-8")

    def handle(self, text, remote=False):
        """remote: the request came from the local API, so reading files needs a yes at the PC."""
        self.remote = remote
        try:
            return self._handle(text.strip()[:2000]) or "No results."
        except Exception as error:  # every failure reaches the user as a sentence
            return f"Couldn’t do that: {error}"

    def _model(self, **request):
        reply = worker.handle(request)
        return reply["text"]

    def _handle(self, text):
        if not text:
            return "Type a request."
        line = normalize(text)
        parts = [p.strip() for p in line.split("|")]
        command = parts[0].lower()
        if len(parts) > 1 and command in ("search", "read", "reveal", "create", "copy", "move", "rename", "trash",
                                          "recycle", "summarize", "web", "app", "page"):
            return self._command(command, parts[1:], text)
        if command.startswith("chat:"):
            return self._model(tool="chat", text=line[5:].strip())
        pick = re.fullmatch(r"(?:open|show|go to) (?:the )?(?:result )?([1-8]|first|second|third)(?: one| result| link)?[.!]?", line, re.I)
        if pick and self.hits:
            word = pick[1].lower()
            return self._open_hit({"first": 0, "second": 1, "third": 2}.get(word, int(word) - 1 if word.isdigit() else 0))
        # "lock my PC" means what "lock my computer" means to the shared skill patterns.
        shared = re.sub(r"\bpc\b", "computer", text, flags=re.I)
        if planner.skill_arg(shared) and not planner.BLOCK.match(shared):
            return self._dispatch("skill", planner.skill_arg(shared), text)
        plan = json.loads(planner.plan(text))
        reply = self._dispatch(plan["tool"], plan["arg"], text)
        then = plan.get("then")
        if then and reply != "Cancelled.":
            if then in ("note", "document", "save"):
                reply += "\n\n" + self._draft(reply)
            elif then == "mail":
                reply += "\n\n" + self._mail(reply)
            else:
                reply += "\n\n" + NOT_PORTED["message"]
        return reply

    def _command(self, command, args, text):
        arg = args[0]
        if command == "web":
            return self._search(arg, inferred=False)
        if command == "app":
            return skills.launch(arg) if skills.WINDOWS else "That only works on Windows."
        if command == "page":
            return self._page(arg)
        if self.remote and command in ("search", "read", "summarize") and not self.confirm(
                f"Let another program {command} your files?", arg):
            return "Cancelled."
        if command == "search":
            found = self.files.search(arg)
            return "\n".join([f"{len(found)} results"] + found)
        if command == "read":
            return self.files.read(arg)
        if command == "summarize":
            return self._model(mode="summary", text="Summarize this document.", source=self.files.read(arg))
        if command == "reveal":
            path = self.files.checked(arg)
            # startfile runs whatever it is given: only ever hand it a real folder ("x.exe\\y" has a file as parent).
            if not path.exists() or not path.parent.is_dir():
                return "That file does not exist."
            os.startfile(str(path.parent), "explore")
            return "Opened the folder."
        if command in ("trash", "recycle"):
            path = self.files.checked(arg)
            if not self.confirm("Move to the Recycle Bin?", str(path)):
                return "Cancelled."
            return f"Moved to the Recycle Bin: {self.files.recycle(path)}"
        if len(args) < 2:
            return f"Use {command} | path | " + ("text." if command == "create" else "destination.")
        if command == "create":
            path, body = self.files.target(arg), text.split("|", 2)[2].strip()
            if not self.confirm("Create this file?", f"{path}\n\nwith this text:\n{body}"):
                return "Cancelled."
            return f"Created {self.files.create(path, body)}"
        source, destination = self.files.checked(arg), self.files.checked(args[1])
        if not self.confirm(f"{command.title()} this?", f"{source}\nto\n{destination}"):
            return "Cancelled."
        return f"Done: {self.files.move(source, destination, copy=command == 'copy')}"

    def _dispatch(self, tool, arg, text):
        if tool == "skill":
            skill = skills.parse(arg)
            if not skill:
                return f"I don’t know how to do “{arg}”."
            question = skills.confirm_text(skill)
            if question and not self.confirm(question, "This acts on your PC directly."):
                return "Cancelled."
            return skills.run(skill)
        if tool == "web":
            return self._search(arg or text, inferred=True)
        if tool == "site":
            return self._site(arg)
        if tool == "play":
            self.open_url("https://www.youtube.com/results?" + urllib.parse.urlencode({"search_query": arg}))
            return f"Opened YouTube results for “{arg}”."
        if tool == "page":
            return self._page(text)
        if tool == "launch":
            return skills.launch(arg) if skills.WINDOWS else "That only works on Windows."
        if tool == "files":
            if not self.confirm("Search your added folders?", arg):
                return "Cancelled."
            return self._command("search", [arg], text)
        if tool == "read":
            found = [p for p in self.files.search(arg) if os.path.basename(p).casefold() == arg.casefold()]
            if not found:
                return f"I can’t find {arg} in your added folders."
            if not self.confirm("Read this file?", found[0]):
                return "Cancelled."
            return self.files.read(found[0])
        if tool in ("note", "document"):
            return self._draft(arg) if arg else "What should the draft say?"
        if tool == "mail":
            return self._mail(arg) if arg else "What should the draft say?"
        if tool in NOT_PORTED:
            return NOT_PORTED[tool]
        if tool in ("windows", "cursor", "display", "time", "chat"):
            return self._model(tool=tool, text=text)
        if tool == "clarify":
            return f"I’m not sure what you meant. Say “chat: {text}” to get an answer, or “search for {text}”."
        return UNSUPPORTED

    def _search(self, query, inferred):
        order = query.lower().startswith("order ")
        if (inferred or PRIVATE.search(query) or len(query) > 240) and not self.confirm("Search the web?", query):
            return "Cancelled."
        try:
            self.hits = web.search(query)
        except (OSError, ValueError):
            self.hits = []
        if not self.hits:
            self.open_url(web.search_url(query))
            return "I opened the search in your browser but couldn’t read the results here." + (ORDER_NOTE if order else "")
        pick = web.best(self.hits, query)
        others = [f"{i + 1}. {web.host(h['url'])}" for i, h in enumerate(self.hits) if i != pick][:3]
        reply = self._open_hit(pick) + (ORDER_NOTE if order else "")
        return reply + (f" Say “open result N” for another: {', '.join(others)}." if others else "")

    def _open_hit(self, index):
        if not 0 <= index < len(self.hits):
            return "Choose one of the listed results."
        hit = self.hits[index]
        self.page_url = web.allowed(hit["url"])
        self.open_url(self.page_url)
        return f"Opened {hit['title'].strip()} ({web.host(self.page_url)})."

    def _site(self, arg):
        if arg.startswith(planner.PANE):
            pane = skills.SETTINGS_PANES.get(arg[len(planner.PANE):])
            if not pane or not skills.WINDOWS:
                return "I don’t have that settings page on Windows."
            os.startfile("ms-settings:" + pane)
            return "Opened that settings page."
        self.page_url = web.allowed(arg)
        self.open_url(self.page_url)
        return f"Opened {web.host(arg)}."

    def _page(self, goal):
        url = re.search(r"https?://\S+", goal)
        url = url[0].rstrip(".,)") if url else self.page_url
        if not url:
            return "Open a site through me first, or paste its address. I can’t see your browser’s current tab."
        if not self.confirm("Fetch and read this page?", url):
            return "Cancelled."
        final, html = web.fetch(url)
        body = web.page_text(html)
        if not body:
            return "I got no readable text from that page. It may need JavaScript or a sign-in."
        return self._model(mode="summary", text=goal[:500], source=body) + "\n" + final

    def _draft(self, body):
        folder = Path.home() / "Documents" / "NOCA"
        folder.mkdir(parents=True, exist_ok=True)
        path = folder / time.strftime("draft-%Y%m%d-%H%M%S.txt")
        with open(path, "x", encoding="utf-8") as f:
            f.write(body)
        if skills.WINDOWS:
            os.startfile(str(path))
        return f"Saved a draft to {path}."

    def _mail(self, body):
        if not self.confirm("Open an email draft?", body[:1500]):
            return "Cancelled."
        self.open_url("mailto:?" + urllib.parse.urlencode({"body": body[:1500]}, quote_via=urllib.parse.quote))
        return "Asked your mail app for a draft. I never send it."

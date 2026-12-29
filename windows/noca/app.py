"""NOCA for Windows: a small Tk chat window.  app.py [--health | --once "request"]"""
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "mac-local"))  # the shared planner.py and worker.py
sys.path.insert(0, str(HERE))  # ahead of it, so "import assistant" finds the Windows engine

import queue
import threading

import assistant
from core import Core, showable
from remote import Remote


def main():
    if "--health" in sys.argv:
        line = assistant.health()
        print(line)
        sys.exit(0 if line.startswith("OK") else 1)
    if "--once" in sys.argv:  # no window: every confirmation is answered "no"
        print(Core(lambda *a: False, assistant.HOME).handle(sys.argv[-1]))
        return

    import tkinter as tk
    from tkinter import filedialog, messagebox, scrolledtext

    ui = queue.Queue()  # Tk may only be touched from its own thread
    busy = threading.Lock()

    def confirm(title, detail):
        done, answer = threading.Event(), []

        def ask():
            root.deiconify()
            root.lift()
            if not showable(detail):  # never ask for a yes to something that can't be shown in full
                messagebox.showwarning(title, "It is too long, or has hidden characters, to show for approval. I did nothing.", parent=root)
                done.set()
                return
            answer.append(messagebox.askokcancel(title, detail, default=messagebox.CANCEL, parent=root))
            done.set()

        ui.put(ask)
        done.wait()
        return bool(answer and answer[0])

    core = Core(confirm, assistant.HOME)

    root = tk.Tk()
    root.title("NOCA")
    root.geometry("640x520")
    log = scrolledtext.ScrolledText(root, wrap="word", state="disabled", font=("Segoe UI", 10))
    entry = tk.Entry(root, font=("Segoe UI", 11))
    status = tk.Label(root, anchor="w", text="Ready. Win+H dictates.")

    def say(who, text):
        log.configure(state="normal")
        log.insert("end", f"{who}: {text}\n\n")
        log.configure(state="disabled")
        log.see("end")

    def run(text, remote_call=True):
        """Run one request on this thread. None means busy."""
        if not busy.acquire(blocking=False):
            return None
        try:
            ui.put(lambda: (say("You", text), status.configure(text="Working… the first request loads the model.")))
            reply = core.handle(text, remote_call)
            ui.put(lambda: (say("NOCA", reply), status.configure(text="Ready.")))
            return reply
        finally:
            busy.release()

    def send(_=None):
        text = entry.get().strip()
        if text and not busy.locked():
            entry.delete(0, "end")
            threading.Thread(target=run, args=(text, False), daemon=True).start()
        elif text:
            status.configure(text="Still working on the last request.")

    def add_folder():
        folder = filedialog.askdirectory(parent=root)
        if folder:
            try:
                core.add_folder(folder)
                say("NOCA", f"Files can now use {folder}")
            except ValueError as error:
                say("NOCA", str(error))

    remote = Remote(run, assistant.HOME)
    remote.stop()  # off at every start; clears a file left by a crash
    api_on = tk.BooleanVar(value=False)

    bar = tk.Frame(root)
    tk.Button(bar, text="Add folder", command=add_folder).pack(side="left")
    tk.Checkbutton(bar, text="Let local programs call NOCA", variable=api_on,
                   command=lambda: remote.start() if api_on.get() else remote.stop()).pack(side="left", padx=8)
    bar.pack(fill="x", padx=8, pady=4)
    log.pack(fill="both", expand=True, padx=8)
    status.pack(fill="x", padx=8, side="bottom")
    row = tk.Frame(root)
    entry.pack(in_=row, side="left", fill="x", expand=True)
    tk.Button(row, text="Send", command=send).pack(side="left", padx=(8, 0))
    row.pack(fill="x", padx=8, pady=4, side="bottom", before=log)
    entry.lift()
    entry.bind("<Return>", send)
    entry.focus_set()

    def pump():
        while not ui.empty():
            ui.get()()
        root.after(80, pump)

    pump()
    try:
        root.mainloop()
    finally:
        remote.stop()


if __name__ == "__main__":
    main()

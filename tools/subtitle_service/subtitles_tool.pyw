"""HomeTunes Subtitles: the window on the PC.

Lists videos where no subtitles could be found, with Make subtitles (Whisper),
Find again, and Check now. Talks to the background service on this PC.
"""
import json
import os
import subprocess
import sys
import threading
import tkinter as tk
import urllib.request
from tkinter import messagebox, ttk

import hts_core as core

HERE = os.path.dirname(os.path.abspath(__file__))
PORT = core.load_config()["port"]
BASE = "http://127.0.0.1:%d" % PORT
LANG_LABELS = [("eng", "English"), ("pol", "Polish"), ("spa", "Spanish"), ("ger", "German")]
STATE_TEXT = {"none": "Nothing found online", "failed": "Making failed", "making": "Making…",
              "made": "Made", "found": "Found", None: "Waiting to be looked for"}


def api(path, body=None, timeout=10):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method="POST" if body is not None else "GET",
                                 headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def start_service():
    pyw = os.path.join(os.path.dirname(sys.executable), "pythonw.exe")
    subprocess.Popen([pyw if os.path.exists(pyw) else sys.executable, os.path.join(HERE, "hts_service.py")],
                     cwd=HERE, creationflags=getattr(subprocess, "DETACHED_PROCESS", 0))


class App(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("HomeTunes Subtitles")
        self.geometry("980x620")
        self.minsize(760, 420)
        self.lang = tk.StringVar(value="eng")
        self.filter_kind = tk.StringVar(value="All")
        self.rows = []

        top = ttk.Frame(self, padding=(10, 8))
        top.pack(fill="x")
        self.status = ttk.Label(top, text="Connecting…")
        self.status.pack(side="left")
        ttk.Button(top, text="Check now…", command=self.check_now).pack(side="right")

        bar = ttk.Frame(self, padding=(10, 0))
        bar.pack(fill="x")
        ttk.Label(bar, text="Language:").pack(side="left")
        for code, name in LANG_LABELS:
            ttk.Radiobutton(bar, text=name, value=code, variable=self.lang, command=self.load_list).pack(side="left", padx=4)
        ttk.Label(bar, text="   Show:").pack(side="left")
        kinds = ttk.Combobox(bar, textvariable=self.filter_kind, state="readonly", width=12,
                             values=["All", "Films", "TV Shows", "Anime", "Home videos"])
        kinds.pack(side="left", padx=4)
        kinds.bind("<<ComboboxSelected>>", lambda _e: self.fill_list())

        mid = ttk.PanedWindow(self, orient="vertical")
        mid.pack(fill="both", expand=True, padx=10, pady=8)

        lf = ttk.Labelframe(mid, text="No subtitles found online")
        self.tree = ttk.Treeview(lf, columns=("kind", "state"), selectmode="extended")
        self.tree.heading("#0", text="Video")
        self.tree.heading("kind", text="Kind")
        self.tree.heading("state", text="")
        self.tree.column("#0", width=560)
        self.tree.column("kind", width=110)
        self.tree.column("state", width=200)
        sb = ttk.Scrollbar(lf, orient="vertical", command=self.tree.yview)
        self.tree.configure(yscrollcommand=sb.set)
        self.tree.pack(side="left", fill="both", expand=True)
        sb.pack(side="right", fill="y")
        mid.add(lf, weight=3)

        jf = ttk.Labelframe(mid, text="Making")
        self.jobs = ttk.Treeview(jf, columns=("state", "pct"), height=5)
        self.jobs.heading("#0", text="Video")
        self.jobs.heading("state", text="")
        self.jobs.heading("pct", text="%")
        self.jobs.column("#0", width=620)
        self.jobs.column("state", width=200)
        self.jobs.column("pct", width=60, anchor="e")
        self.jobs.pack(fill="both", expand=True)
        mid.add(jf, weight=1)

        btns = ttk.Frame(self, padding=(10, 0, 10, 10))
        btns.pack(fill="x")
        self.make_btn = ttk.Button(btns, text="Make subtitles", command=self.make)
        self.make_btn.pack(side="left")
        ttk.Button(btns, text="Find again", command=self.find_again).pack(side="left", padx=6)
        ttk.Button(btns, text="Stop making", command=self.stop).pack(side="left")
        ttk.Label(btns, text="Making writes English subtitles from the sound (other languages are translated into English).",
                  foreground="#666").pack(side="right")

        self.after(100, self.first_connect)

    # -- connection
    def first_connect(self):
        try:
            api("/status")
        except OSError:
            start_service()
            self.status.configure(text="Starting the background service…")
            self.after(3000, self.first_connect)
            return
        self.load_list()
        self.poll()

    def poll(self):
        try:
            st = api("/status")
            sw = st["sweep"]
            text = "Last full check: %s   ·   Downloads left today: %d" % (
                (st["lastSweep"] or "never").replace("T", " "), st["downloadsLeftToday"])
            if sw["running"]:
                text += "   ·   Checking… %d checked, %d found" % (sw["checked"], sw["found"])
            self.status.configure(text=text)
            self.show_jobs(st["jobs"])
        except OSError:
            self.status.configure(text="The background service isn't answering.")
        self.after(2000, self.poll)

    # -- the list
    def load_list(self):
        lang = self.lang.get()  # read on the window's own thread

        def work():
            try:
                rows = api("/missing?lang=" + lang)["videos"]
            except OSError:
                rows = []
            self.after(0, lambda: self.set_rows(rows))
        threading.Thread(target=work, daemon=True).start()

    def set_rows(self, rows):
        self.rows = rows
        self.fill_list()

    def fill_list(self):
        self.tree.delete(*self.tree.get_children())
        kind = self.filter_kind.get()
        for r in self.rows:
            if kind != "All" and r.get("kind") != kind:
                continue
            self.tree.insert("", "end", iid=r["id"], text=r.get("name") or r["id"],
                             values=(r.get("kind", ""), STATE_TEXT.get(r.get("status"), r.get("status") or "")))
        self.make_btn.configure(state="normal" if self.lang.get() == "eng" else "disabled")

    def show_jobs(self, jobs):
        seen = set()
        for j in jobs:
            seen.add(j["id"])
            vals = ({"queued": "Waiting", "making": "Making", "done": "Made", "failed": "Failed: " + (j.get("message") or ""),
                     "stopped": "Stopped"}.get(j["state"], j["state"]), j.get("percent", 0))
            if self.jobs.exists(j["id"]):
                self.jobs.item(j["id"], values=vals)
            else:
                self.jobs.insert("", "end", iid=j["id"], text=j.get("name") or j["id"], values=vals)
            if j["state"] == "done" and self.tree.exists(j["id"]):
                self.tree.delete(j["id"])

    def selected(self):
        return list(self.tree.selection())

    # -- actions
    def make(self):
        ids = self.selected()
        if not ids:
            messagebox.showinfo("Make subtitles", "Choose one or more videos first.")
            return
        for vid in ids:
            api("/make", {"id": vid})

    def stop(self):
        ids = list(self.jobs.selection()) or self.selected()
        for vid in ids:
            api("/make/stop", {"id": vid})

    def find_again(self):
        ids = self.selected()
        lang = self.lang.get()
        if not ids:
            return

        def work():
            found = 0
            for vid in ids:
                if vid.startswith("file:"):
                    continue
                try:
                    r = api("/find", {"id": vid, "langs": [lang]}, timeout=300)
                    found += r["result"].get(lang) == "found"
                except OSError:
                    pass
            self.after(0, lambda: (messagebox.showinfo("Find again", "Found %d of %d." % (found, len(ids))), self.load_list()))
        threading.Thread(target=work, daemon=True).start()

    def check_now(self):
        extra = messagebox.askyesnocancel(
            "Check now", "Check every video for English subtitles now.\n\nAlso look for Polish, Spanish and German?")
        if extra is None:
            return
        langs = ["eng"] + (["pol", "spa", "ger"] if extra else [])
        try:
            api("/sweep", {"langs": langs})
        except urllib.error.HTTPError as e:
            if e.code == 409:
                messagebox.showinfo("Check now", "A check is already running.")
                return
            raise
        self.after(5000, self.load_list)


if __name__ == "__main__":
    App().mainloop()

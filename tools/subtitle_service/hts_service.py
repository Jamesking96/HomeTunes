"""HomeTunes Subtitles service: runs in the background on the PC.

- Checks new videos every few minutes, and everything each night (English only).
- Makes subtitles with Whisper when asked (from the PC tool or HomeTunes), one at a time.
- Answers on http://<this PC>:8097 for HomeTunes and the PC tool (home network only).
- Hands HomeTunes the timeline previews the download sorter keeps next to each video
  (GET /previews, GET /previews/sheet; 10 Dec 2026, see hts_previews.py).
"""
import datetime as _dt
import ipaddress
import json
import queue
import re
import sys
import threading
import time
import traceback
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import hts_core as core
import hts_previews as previews

subs = core.Subtitles()
preview_paths = previews.Paths(subs.jf)   # timeline previews (10 Dec 2026)
work_lock = threading.Lock()  # sweeps and finds share Open Subtitles' daily allowance

jobs = {}           # id -> {id, name, state: queued|making|done|failed|stopped, percent, message, srt}
job_order = []
job_queue = queue.Queue()
current_cancel = {}
sweep_status = {"running": False, "checked": 0, "found": 0, "missing": 0, "startedBy": None}


# ---------------------------------------------------------------- making, one at a time

def _job_worker():
    pct = re.compile(r"(\d{1,3})%")
    while True:
        vid = job_queue.get()
        job = jobs.get(vid)
        if not job or job["state"] != "queued":
            continue
        cancel = threading.Event()
        current_cancel[vid] = cancel
        job.update(state="making", percent=0, message="Starting")

        def on_line(line, job=job):
            m = pct.search(line)
            if m:
                job["percent"] = min(100, int(m.group(1)))
            if line.strip():
                job["message"] = line.strip()[:200]

        try:
            job["srt"] = subs.make(vid, on_line=on_line, cancel=cancel)
            job.update(state="done", percent=100, message="Made")
        except Exception as e:  # noqa: BLE001 - shown to the person
            stopped = cancel.is_set()
            job.update(state="stopped" if stopped else "failed", message=str(e))
            if not stopped:
                core.log("making failed for %s: %s" % (job.get("name"), e))
        finally:
            current_cancel.pop(vid, None)


def queue_make(vid):
    job = jobs.get(vid)
    if job and job["state"] in ("queued", "making"):
        return job
    rec = subs.state.data["items"].get(vid, {})
    name = rec.get("name")
    if not name and not vid.startswith("file:"):
        it = subs.jf.item(vid)
        name = core.video_name(it) if it else vid
    job = {"id": vid, "name": name or vid, "state": "queued", "percent": 0, "message": "Waiting", "srt": None,
           "asked": _dt.datetime.now().isoformat(timespec="seconds")}
    jobs[vid] = job
    if vid in job_order:
        job_order.remove(vid)
    job_order.append(vid)
    job_queue.put(vid)
    return job


# ---------------------------------------------------------------- automatic checks

def run_sweep(langs=None, started_by="nightly", videos=None):
    if not work_lock.acquire(blocking=False):
        return False
    sweep_status.update(running=True, checked=0, found=0, missing=0, startedBy=started_by)

    def progress(t, _it):
        sweep_status.update(checked=t["checked"], found=t["found"], missing=t["missing"])

    try:
        subs.sweep(videos=videos, langs=langs, progress=progress)
    except Exception:  # noqa: BLE001
        core.log("sweep failed:\n" + traceback.format_exc())
    finally:
        sweep_status["running"] = False
        work_lock.release()
    return True


def _scheduler():
    cfg = subs.cfg
    while True:
        try:
            now = _dt.datetime.now()
            st = subs.state.data
            # New videos.
            last_new = st.get("lastNewCheck")
            if not last_new:
                st["lastNewCheck"] = now.isoformat(timespec="seconds")
                subs.state.save()
            elif (now - _dt.datetime.fromisoformat(last_new)).total_seconds() >= cfg["newVideoCheckMinutes"] * 60:
                since = (_dt.datetime.fromisoformat(last_new) - _dt.timedelta(minutes=5))
                since_utc = since.astimezone(_dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
                new = subs.new_videos(since_utc)
                st["lastNewCheck"] = now.isoformat(timespec="seconds")
                subs.state.save()
                if new:
                    core.log("%d new video(s); checking them" % len(new))
                    run_sweep(started_by="new videos", videos=new)
            # Nightly, or straight away if the PC was off at night.
            hh, mm = (int(x) for x in cfg["nightlyAt"].split(":"))
            last = st.get("lastSweep")
            last_dt = _dt.datetime.fromisoformat(last) if last else None
            tonight = now.replace(hour=hh, minute=mm, second=0, microsecond=0)
            due = last_dt is None or (now >= tonight and last_dt < tonight) or (now - last_dt).total_seconds() > 26 * 3600
            if due:
                run_sweep(started_by="nightly")
        except Exception:  # noqa: BLE001
            core.log("scheduler:\n" + traceback.format_exc())
        time.sleep(60)


# ---------------------------------------------------------------- the network side

def _private(addr):
    try:
        ip = ipaddress.ip_address(addr)
        return ip.is_private or ip.is_loopback
    except ValueError:
        return False


class Handler(BaseHTTPRequestHandler):
    server_version = "HomeTunesSubtitles/1"

    def log_message(self, *_):
        pass

    def _send(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if not n:
            return {}
        try:
            return json.loads(self.rfile.read(n))
        except ValueError:
            return {}

    def _guard(self):
        if not _private(self.client_address[0]):
            self._send(403, {"error": "home network only"})
            return False
        # A web page open in a browser at home isn't HomeTunes (23 Dec 2026): browsers say where a
        # request comes from, HomeTunes and the PC tool don't.
        if self.headers.get("Origin") or self.headers.get("Sec-Fetch-Site", "none") != "none":
            self._send(403, {"error": "not from a web page"})
            return False
        return True

    def do_GET(self):  # noqa: N802
        if not self._guard():
            return
        u = urllib.parse.urlparse(self.path)
        q = urllib.parse.parse_qs(u.query)
        if u.path == "/status":
            self._send(200, {
                "lastSweep": subs.state.data.get("lastSweep"),
                "downloadsToday": subs.state.downloads_today(),
                "downloadsLeftToday": subs.quota_left(),
                "sweep": sweep_status,
                "jobs": [jobs[v] for v in job_order[-50:]],
            })
        elif u.path == "/missing":
            lang = (q.get("lang") or ["eng"])[0]
            self._send(200, {"videos": subs.missing_list(lang)})
        elif u.path == "/video":
            vid = (q.get("id") or [""])[0]
            rec = subs.state.data["items"].get(vid, {})
            self._send(200, {"id": vid, "langs": rec.get("langs", {}), "got": rec.get("got", {}),
                             "job": jobs.get(vid), "engine": bool(core.os.path.exists(subs.cfg["whisper"]["exe"]))})
        elif u.path == "/previews":
            vid = (q.get("id") or [""])[0]
            if not previews.valid_id(vid):
                return self._send(400, {"error": "id needed"})
            path = preview_paths.of(vid)
            got = previews.info(path) if path else None
            self._send(200 if got else 404, got or {"error": "no previews"})
        elif u.path == "/previews/sheet":
            vid = (q.get("id") or [""])[0]
            try:
                n = int((q.get("n") or ["-1"])[0])
            except ValueError:
                n = -1
            if not previews.valid_id(vid) or n < 0:
                return self._send(400, {"error": "id and n needed"})
            path = preview_paths.of(vid)
            sheet = previews.sheet_path(path, n) if path else None
            if not sheet:
                return self._send(404, {"error": "no such sheet"})
            with open(sheet, "rb") as f:
                body = f.read()
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "max-age=86400")
            self.end_headers()
            self.wfile.write(body)
        else:
            self._send(404, {"error": "not found"})

    def do_POST(self):  # noqa: N802
        if not self._guard():
            return
        b = self._body()
        path = urllib.parse.urlparse(self.path).path
        if path == "/make":
            vid = b.get("id")
            if not vid:
                return self._send(400, {"error": "id needed"})
            self._send(200, queue_make(vid))
        elif path == "/make/stop":
            vid = b.get("id")
            job = jobs.get(vid)
            if job and job["state"] == "queued":
                job.update(state="stopped", message="Stopped")
            if vid in current_cancel:
                current_cancel[vid].set()
            self._send(200, job or {})
        elif path == "/find":
            vid, langs = b.get("id"), b.get("langs") or ["eng"]
            if not vid:
                return self._send(400, {"error": "id needed"})
            it = subs.jf.item(vid)
            if not it:
                return self._send(404, {"error": "unknown video"})
            out = {}
            # A sweep holds the lock between videos only briefly; wait a little for it.
            if not work_lock.acquire(timeout=20):
                return self._send(409, {"error": "busy checking; try again shortly"})
            try:
                rec = subs.state.item(vid)
                for c in ("kind",):
                    rec.setdefault(c, "")
                for lang in langs:
                    if core.has_language(it.get("MediaStreams"), lang, subs.cfg):
                        out[lang] = "has"
                    else:
                        out[lang] = subs.find(it, lang, force=True)
                if "found" in out.values():
                    subs.jf.refresh(vid)
            finally:
                work_lock.release()
            self._send(200, {"id": vid, "result": out})
        elif path == "/sweep":
            langs = b.get("langs") or subs.cfg["autoLanguages"]
            started = threading.Thread(target=run_sweep, args=(langs, "asked"), daemon=True)
            if sweep_status["running"]:
                return self._send(409, {"error": "already checking"})
            started.start()
            self._send(200, {"started": True, "langs": langs})
        else:
            self._send(404, {"error": "not found"})


def main():
    core.log("service starting")
    threading.Thread(target=_job_worker, daemon=True).start()
    threading.Thread(target=_scheduler, daemon=True).start()
    srv = ThreadingHTTPServer(("0.0.0.0", subs.cfg["port"]), Handler)
    core.log("listening on port %d" % subs.cfg["port"])
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    sys.exit(main())

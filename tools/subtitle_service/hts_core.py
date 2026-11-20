"""HomeTunes Subtitles: the shared parts.

Checks which videos have subtitles, finds missing ones through Jellyfin's
Open Subtitles plugin, and makes them with Faster-Whisper (the engine
Subtitle Edit uses) when none can be found.

Only Python's own library is used. Settings: config.json (beside this
folder) and secrets.json (the Jellyfin key, never shared).
"""
import datetime as _dt
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG_FILE = os.path.join(ROOT, "config.json")
SECRETS_FILE = os.path.join(ROOT, "secrets.json")
STATE_FILE = os.path.join(ROOT, "state.json")
LOG_FILE = os.path.join(ROOT, "log.txt")

# Jellyfin's three-letter codes, and every code a subtitle stream may carry.
LANGUAGES = {
    "eng": {"name": "English", "codes": {"eng", "en"}, "file": "en"},
    "pol": {"name": "Polish", "codes": {"pol", "pl"}, "file": "pl"},
    "spa": {"name": "Spanish", "codes": {"spa", "es"}, "file": "es"},
    "ger": {"name": "German", "codes": {"ger", "deu", "de"}, "file": "de"},
}

DEFAULT_CONFIG = {
    # Which Jellyfin libraries count as which kind (name in Jellyfin -> kind).
    "libraries": {"Movies": "Films", "Shows": "TV Shows", "Anime": "Anime"},
    # Folders of home videos that aren't in Jellyfin (checked on disk).
    "homeVideoFolders": [],
    # Automatic checks look for English only.
    "autoLanguages": ["eng"],
    # The manual script offers these too.
    "extraLanguages": ["pol", "spa", "ger"],
    # Count a subtitle with no language set as English.
    "unlabelledCountsAsEnglish": True,
    # Open Subtitles' free account allows a limited number a day.
    "maxDownloadsPerDay": 20,
    # Try again for videos where nothing was found after this many days.
    "retryNotFoundDays": 30,
    "nightlyAt": "03:00",
    "newVideoCheckMinutes": 15,
    "port": 8097,
    "whisper": {
        "exe": os.path.join(ROOT, "engine", "Faster-Whisper-XXL", "faster-whisper-xxl.exe"),
        "model": "medium",
        "modelDir": os.path.join(ROOT, "engine", "models"),
        "device": "cuda",
    },
}

VIDEO_EXTS = {".mkv", ".mp4", ".avi", ".m4v", ".mov", ".wmv", ".ts", ".webm", ".mpg", ".mpeg"}
SUB_EXTS = {".srt", ".ass", ".ssa", ".vtt", ".sub", ".idx", ".sup"}

_lock = threading.RLock()


def log(msg):
    line = _dt.datetime.now().strftime("%Y-%m-%d %H:%M:%S") + "  " + msg
    with _lock:
        try:
            with open(LOG_FILE, "a", encoding="utf-8") as f:
                f.write(line + "\n")
        except OSError:
            pass
    try:
        print(line, flush=True)
    except (OSError, ValueError, UnicodeEncodeError):
        pass


def _merge(base, extra):
    out = dict(base)
    for k, v in (extra or {}).items():
        out[k] = _merge(out[k], v) if isinstance(v, dict) and isinstance(out.get(k), dict) else v
    return out


def load_config():
    cfg = DEFAULT_CONFIG
    if os.path.exists(CONFIG_FILE):
        with open(CONFIG_FILE, encoding="utf-8-sig") as f:
            cfg = _merge(DEFAULT_CONFIG, json.load(f))
    else:
        with open(CONFIG_FILE, "w", encoding="utf-8") as f:
            json.dump(DEFAULT_CONFIG, f, indent=2)
    with open(SECRETS_FILE, encoding="utf-8-sig") as f:
        cfg = dict(cfg, **json.load(f))
    return cfg


# ---------------------------------------------------------------- state

class State:
    """What's known about each video, kept in state.json.

    items[id] = {name, kind, path, langs: {code: status}, tried: {code: iso},
                 source: {code: 'found'|'made'|'had'}}
    status: 'has' | 'found' | 'none' (nothing found) | 'made' | 'failed'
    """

    def __init__(self):
        self.data = {"items": {}, "downloads": {}, "lastSweep": None, "lastNewCheck": None}
        if os.path.exists(STATE_FILE):
            try:
                with open(STATE_FILE, encoding="utf-8") as f:
                    self.data.update(json.load(f))
            except (OSError, ValueError):
                log("state.json couldn't be read; starting fresh")

    def save(self):
        with _lock:
            tmp = STATE_FILE + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.data, f, indent=1)
            os.replace(tmp, STATE_FILE)

    def item(self, vid):
        return self.data["items"].setdefault(vid, {"langs": {}, "tried": {}})

    def downloads_today(self):
        return self.data["downloads"].get(_dt.date.today().isoformat(), 0)

    def count_download(self):
        day = _dt.date.today().isoformat()
        self.data["downloads"] = {day: self.data["downloads"].get(day, 0) + 1}


# ---------------------------------------------------------------- Jellyfin

class Jellyfin:
    def __init__(self, cfg):
        self.url = cfg["jellyfinUrl"].rstrip("/")
        self.key = cfg["jellyfinApiKey"]

    def _req(self, path, method="GET", timeout=60):
        req = urllib.request.Request(self.url + path, method=method, data=b"" if method == "POST" else None)
        req.add_header("Authorization", 'MediaBrowser Client="HomeTunes Subtitles", Token="%s"' % self.key)
        with urllib.request.urlopen(req, timeout=timeout) as r:
            body = r.read()
        return json.loads(body) if body else None

    def libraries(self):
        return self._req("/Library/VirtualFolders")

    def videos(self, parent_id=None, since=None):
        q = {
            "Recursive": "true",
            "IncludeItemTypes": "Movie,Episode",
            "Fields": "MediaStreams,Path,DateCreated",
            "Limit": "100000",
        }
        if parent_id:
            q["ParentId"] = parent_id
        if since:
            q["MinDateLastSaved"] = since
        return self._req("/Items?" + urllib.parse.urlencode(q))["Items"]

    def item(self, item_id):
        q = urllib.parse.urlencode({"Ids": item_id, "Fields": "MediaStreams,Path,DateCreated"})
        items = self._req("/Items?" + q)["Items"]
        return items[0] if items else None

    def search_subtitles(self, item_id, lang):
        return self._req("/Items/%s/RemoteSearch/Subtitles/%s" % (item_id, lang), timeout=120) or []

    def download_subtitle(self, item_id, sub_id):
        self._req("/Items/%s/RemoteSearch/Subtitles/%s" % (item_id, urllib.parse.quote(sub_id)), "POST", timeout=180)

    def refresh(self, item_id):
        q = urllib.parse.urlencode({"MetadataRefreshMode": "Default", "ImageRefreshMode": "None",
                                    "ReplaceAllMetadata": "false", "ReplaceAllImages": "false"})
        self._req("/Items/%s/Refresh?%s" % (item_id, q), "POST")


def _is_video_file(item):
    """A real video file (not a collection or folder Jellyfin lists as a film)."""
    if item.get("IsFolder"):
        return False
    return os.path.splitext(item.get("Path") or "")[1].lower() in VIDEO_EXTS | {".iso", ".m2ts", ".vob"}


def video_name(item):
    if item.get("Type") == "Episode":
        s, e = item.get("ParentIndexNumber"), item.get("IndexNumber")
        tag = " S%02dE%02d" % (s, e) if s is not None and e is not None else ""
        return "%s%s - %s" % (item.get("SeriesName", ""), tag, item.get("Name", ""))
    year, name = item.get("ProductionYear"), item.get("Name", "")
    return "%s (%s)" % (name, year) if year and "(%s)" % year not in name else name


_WORD = re.compile(r"[a-z0-9]+")
_SMALL = {"the", "a", "an", "of", "and", "in", "on", "to", "at", "movie", "film", "part"}


def _words(text):
    return [w for w in _WORD.findall((text or "").lower()) if w not in _SMALL]


def _looks_like(item, result):
    """A search result that wasn't matched to the file by its hash: does its name fit the video?

    Films: most of the title's words, or the year with at least one title word.
    Episodes: the series' words, or the SxxEyy tag."""
    hay = " ".join(_words(" ".join(str(result.get(k) or "") for k in ("Name", "Comment"))))
    have = set(hay.split())
    if item.get("Type") == "Episode":
        s, e = item.get("ParentIndexNumber"), item.get("IndexNumber")
        if s is not None and e is not None and ("s%02de%02d" % (s, e)) in hay.replace(" ", ""):
            return True
        title = _words(item.get("SeriesName"))
    else:
        title = _words(item.get("Name"))
    if not title:
        return False
    hits = sum(1 for w in title if w in have)
    if hits >= max(1, (len(title) * 2 + 2) // 3):
        return True
    year = str(item.get("ProductionYear") or "")
    return bool(year) and year in have and hits >= 1


def has_language(streams, lang, cfg):
    codes = LANGUAGES[lang]["codes"]
    for s in streams or []:
        if s.get("Type") != "Subtitle":
            continue
        code = (s.get("Language") or "").lower()
        if code in codes:
            return True
        if not code and lang == "eng" and cfg.get("unlabelledCountsAsEnglish", True):
            return True
    return False


def audio_language(streams):
    for s in streams or []:
        if s.get("Type") == "Audio" and s.get("IsDefault"):
            return (s.get("Language") or "").lower()
    for s in streams or []:
        if s.get("Type") == "Audio":
            return (s.get("Language") or "").lower()
    return ""


# ---------------------------------------------------------------- home videos (on disk)

def _probe_subtitle_langs(path):
    ffprobe = r"C:\Program Files\Jellyfin\Server\ffprobe.exe"
    if not os.path.exists(ffprobe):
        ffprobe = shutil.which("ffprobe") or ""
    if not ffprobe:
        return []
    try:
        out = subprocess.run([ffprobe, "-v", "error", "-select_streams", "s", "-show_entries",
                              "stream_tags=language", "-of", "json", path],
                             capture_output=True, text=True, timeout=60,
                             creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        return [(st.get("tags") or {}).get("language", "") for st in json.loads(out.stdout or "{}").get("streams", [])]
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return []


def home_videos(cfg):
    """Videos in the home-video folders, shaped like Jellyfin items."""
    out = []
    for folder in cfg.get("homeVideoFolders", []):
        for dirpath, _, files in os.walk(folder):
            names = set(files)
            for fn in files:
                base, ext = os.path.splitext(fn)
                if ext.lower() not in VIDEO_EXTS:
                    continue
                path = os.path.join(dirpath, fn)
                streams = [{"Type": "Subtitle", "Language": l} for l in _probe_subtitle_langs(path)]
                for other in names:
                    ob, oe = os.path.splitext(other)
                    if oe.lower() in SUB_EXTS and (ob == base or ob.startswith(base + ".")):
                        tail = ob[len(base):].strip(".").split(".")
                        lang = next((t for t in tail if len(t) in (2, 3)), "")
                        streams.append({"Type": "Subtitle", "Language": lang.lower(), "IsExternal": True})
                out.append({"Id": "file:" + path, "Name": base, "Type": "Video", "Path": path,
                            "MediaStreams": streams, "kind": "Home videos"})
    return out


# ---------------------------------------------------------------- the work

class Subtitles:
    """Check / find / make. One instance per process; methods are thread-safe."""

    def __init__(self):
        self.cfg = load_config()
        self.jf = Jellyfin(self.cfg)
        self.state = State()
        self._lib_kinds = None
        self.quota_hit_on = None
        self.stop_flag = threading.Event()

    # -- what to look at
    def library_kinds(self):
        if self._lib_kinds is None:
            wanted = self.cfg["libraries"]
            self._lib_kinds = {lib["ItemId"]: wanted[lib["Name"]] for lib in self.jf.libraries() if lib["Name"] in wanted}
        return self._lib_kinds

    def all_videos(self):
        vids = []
        for lib_id, kind in self.library_kinds().items():
            for it in self.jf.videos(lib_id):
                if not _is_video_file(it):
                    continue
                it["kind"] = kind
                vids.append(it)
        return vids + home_videos(self.cfg)

    def new_videos(self, since_iso):
        vids = []
        for lib_id, kind in self.library_kinds().items():
            for it in self.jf.videos(lib_id, since=since_iso):
                if it.get("DateCreated", "") >= since_iso and _is_video_file(it):
                    it["kind"] = kind
                    vids.append(it)
        return vids

    def _remember(self, it):
        rec = self.state.item(it["Id"])
        rec.update(name=video_name(it) if it.get("Type") != "Video" else it["Name"],
                   kind=it.get("kind", ""), path=it.get("Path", ""),
                   audio=audio_language(it.get("MediaStreams")))
        return rec

    # -- check
    def check(self, it, langs):
        """Returns the languages this video is missing (and records what it has)."""
        rec = self._remember(it)
        missing = []
        for lang in langs:
            if has_language(it.get("MediaStreams"), lang, self.cfg):
                if rec["langs"].get(lang) not in ("found", "made"):
                    rec["langs"][lang] = "has"
            else:
                missing.append(lang)
                if rec["langs"].get(lang) in ("has", "found", "made"):
                    rec["langs"].pop(lang)  # it went away (file removed)
        return missing

    def _due(self, rec, lang):
        st = rec["langs"].get(lang)
        if st in ("has", "found", "made"):
            return False
        if st == "none":
            when = rec["tried"].get(lang)
            if when:
                age = _dt.datetime.now() - _dt.datetime.fromisoformat(when)
                return age.days >= self.cfg["retryNotFoundDays"]
        return True

    # -- find
    def quota_left(self):
        if self.quota_hit_on == _dt.date.today().isoformat():
            return 0
        return max(0, self.cfg["maxDownloadsPerDay"] - self.state.downloads_today())

    def find(self, it, lang, force=False):
        """Search the free sources for one language. Returns 'found', 'none', 'quota' or 'error'."""
        if it["Id"].startswith("file:"):
            return "none"  # home videos aren't in Jellyfin, so the online search can't see them
        rec = self._remember(it)
        if not force and not self._due(rec, lang):
            return rec["langs"].get(lang, "none")
        if self.quota_left() <= 0:
            return "quota"
        try:
            results = self.jf.search_subtitles(it["Id"], lang)
        except (urllib.error.URLError, OSError, ValueError) as e:
            log("search failed for %s [%s]: %s" % (rec["name"], lang, e))
            return "error"
        rec["tried"][lang] = _dt.datetime.now().isoformat(timespec="seconds")
        # Prefer text subtitles that match this exact file, then the most downloaded.
        results = [r for r in results if (r.get("Format") or "").lower() in ("srt", "ass", "ssa", "vtt", "")]
        # Not made for this exact file: only take it if its name looks like this video.
        results = [r for r in results if r.get("IsHashMatch") or _looks_like(it, r)]
        results.sort(key=lambda r: (bool(r.get("IsHashMatch")), r.get("DownloadCount") or 0), reverse=True)
        if not results:
            rec["langs"][lang] = "none"
            log("nothing found: %s [%s]" % (rec["name"], lang))
            self.state.save()
            return "none"
        for best in results[:3]:
            try:
                self.jf.download_subtitle(it["Id"], best["Id"])
            except urllib.error.HTTPError as e:
                body = ""
                try:
                    body = e.read().decode("utf-8", "replace")[:300]
                except OSError:
                    pass
                if "limit" in body.lower() or "quota" in body.lower() or e.code in (406, 429):
                    self.quota_hit_on = _dt.date.today().isoformat()
                    log("Open Subtitles' daily download limit reached; carrying on tomorrow")
                    self.state.save()
                    return "quota"
                log("download failed for %s [%s] (%s): %s %s" % (rec["name"], lang, best.get("Name"), e.code, body))
                continue
            except (urllib.error.URLError, OSError) as e:
                log("download failed for %s [%s]: %s" % (rec["name"], lang, e))
                return "error"
            self.state.count_download()
            rec["langs"][lang] = "found"
            rec.setdefault("got", {})[lang] = {"name": best.get("Name"), "exact": bool(best.get("IsHashMatch"))}
            log("found: %s [%s] %s%s" % (rec["name"], lang, best.get("Name"),
                                         "" if best.get("IsHashMatch") else " (not an exact match; check the timing)"))
            self.state.save()
            return "found"
        rec["langs"][lang] = "none"
        self.state.save()
        return "none"

    # -- sweeps
    def sweep(self, videos=None, langs=None, progress=None):
        """Check every video (or the ones given); find what's missing while downloads are left."""
        langs = langs or self.cfg["autoLanguages"]
        videos = self.all_videos() if videos is None else videos
        totals = {"checked": 0, "missing": 0, "found": 0, "none": 0, "waiting": 0}
        # Films first, then everything else; newest first inside each.
        order = {"Films": 0, "Home videos": 1, "TV Shows": 2, "Anime": 3}
        videos.sort(key=lambda v: v.get("DateCreated", ""), reverse=True)
        videos.sort(key=lambda v: order.get(v.get("kind"), 9))  # stable: keeps newest first within a kind
        for it in videos:
            if self.stop_flag.is_set():
                break
            totals["checked"] += 1
            for lang in self.check(it, langs):
                totals["missing"] += 1
                rec = self.state.item(it["Id"])
                if not self._due(rec, lang):
                    totals["none"] += 1
                    continue
                if self.quota_left() <= 0:
                    totals["waiting"] += 1
                    continue
                r = self.find(it, lang)
                if r == "found":
                    totals["found"] += 1
                    self._refresh_later(it["Id"])
                elif r == "quota":
                    totals["waiting"] += 1
                else:
                    totals["none"] += 1
            if progress:
                progress(totals, it)
        self.state.data["lastSweep"] = _dt.datetime.now().isoformat(timespec="seconds")
        self.state.save()
        self._flush_refreshes()
        log("sweep done: %(checked)d checked, %(missing)d missing, %(found)d found, %(none)d with none to find, "
            "%(waiting)d waiting for tomorrow's downloads" % totals)
        return totals

    _pending_refresh = set()

    def _refresh_later(self, item_id):
        self._pending_refresh.add(item_id)

    def _flush_refreshes(self):
        for item_id in list(self._pending_refresh):
            try:
                self.jf.refresh(item_id)
            except (urllib.error.URLError, OSError):
                pass
            self._pending_refresh.discard(item_id)

    def missing_list(self, lang="eng"):
        """Videos still without subtitles in this language (nothing found online)."""
        out = []
        for vid, rec in self.state.data["items"].items():
            st = rec.get("langs", {}).get(lang)
            if st in ("none", "failed") or (st is None and lang in rec.get("tried", {})):
                out.append(dict(id=vid, name=rec.get("name"), kind=rec.get("kind"), path=rec.get("path"),
                                status=st, audio=rec.get("audio", "")))
        out.sort(key=lambda r: ({"Films": 0, "Home videos": 1}.get(r["kind"], 2), r["name"] or ""))
        return out

    # -- make (Whisper)
    def make(self, item_id, on_line=None, cancel=None):
        """Makes English subtitles from the video's sound. Returns the .srt path or raises."""
        w = self.cfg["whisper"]
        if not os.path.exists(w["exe"]):
            raise RuntimeError("The Whisper engine isn't installed at " + w["exe"])
        if item_id.startswith("file:"):
            path, audio, it = item_id[5:], "", None
        else:
            it = self.jf.item(item_id)
            if not it:
                raise RuntimeError("Jellyfin doesn't know that video any more")
            path, audio = it["Path"], audio_language(it.get("MediaStreams"))
        if not os.path.exists(path):
            raise RuntimeError("The video file isn't there: " + path)
        rec = self.state.item(item_id)
        if it:
            it["kind"] = rec.get("kind", "")
            self._remember(it)
        base = os.path.splitext(path)[0]
        target = base + ".en.srt"
        if os.path.exists(target):
            target = base + ".en.made.srt"
        # English sound: write down what's said. Any other sound: translate it into English.
        # Sound with no language set: anime is usually Japanese, anything else usually English.
        if audio in ("", "und", "unknown"):
            task = "translate" if rec.get("kind") == "Anime" else "transcribe"
        else:
            task = "transcribe" if audio in ("eng", "en") else "translate"
        tmp = tempfile.mkdtemp(prefix="hts_")
        cmd = [w["exe"], path, "--model", w["model"], "--model_dir", w["modelDir"],
               "--device", w["device"], "--output_format", "srt", "--output_dir", tmp,
               "--task", task, "--standard", "--beep_off", "--print_progress"]
        if task == "transcribe":
            cmd += ["--language", "en"]
        log("making subtitles (%s): %s" % (task, rec.get("name") or path))
        rec["langs"]["eng"] = "making"
        self.state.save()
        try:
            proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                    encoding="utf-8", errors="replace",
                                    creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
            for line in proc.stdout:
                if on_line:
                    on_line(line.rstrip())
                if cancel is not None and cancel.is_set():
                    proc.kill()
                    raise RuntimeError("Stopped")
            proc.wait()
            # The engine sometimes crashes as it closes (0xC0000409) after writing a good file,
            # so a finished .srt with lines in it counts whatever the exit code.
            srts = [f for f in os.listdir(tmp) if f.lower().endswith(".srt")
                    and os.path.getsize(os.path.join(tmp, f)) > 0]
            if not srts:
                raise RuntimeError("Whisper stopped with code %s and wrote nothing" % proc.returncode)
            if proc.returncode != 0:
                log("Whisper closed with code %s, but its subtitles were written" % proc.returncode)
            shutil.move(os.path.join(tmp, srts[0]), target)
        except Exception:
            rec["langs"]["eng"] = "failed"
            self.state.save()
            raise
        finally:
            shutil.rmtree(tmp, ignore_errors=True)
        rec["langs"]["eng"] = "made"
        rec.setdefault("got", {})["eng"] = {"name": os.path.basename(target), "made": True}
        self.state.save()
        if it:
            try:
                self.jf.refresh(item_id)
            except (urllib.error.URLError, OSError):
                pass
        log("made: " + target)
        return target

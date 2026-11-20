"""Check subtitles now (the script you run yourself).

Asks whether to look for Polish, Spanish and German as well as English, then
checks every video and finds what's missing (while today's downloads last).
Goes through the background service when it's running, so the daily allowance
is shared properly; otherwise does the work itself.
"""
import json
import sys
import time
import urllib.request

import hts_core as core

LANG_NAMES = ", ".join(core.LANGUAGES[l]["name"] for l in ("pol", "spa", "ger"))


def ask_extra():
    if "--english-only" in sys.argv:
        return False
    if "--all-languages" in sys.argv:
        return True
    ans = input("Also look for %s subtitles? (y/N): " % LANG_NAMES).strip().lower()
    return ans in ("y", "yes")


def via_service(port, langs):
    base = "http://127.0.0.1:%d" % port
    try:
        req = urllib.request.Request(base + "/sweep", data=json.dumps({"langs": langs}).encode(), method="POST",
                                     headers={"Content-Type": "application/json"})
        urllib.request.urlopen(req, timeout=10).read()
    except urllib.error.HTTPError as e:
        if e.code == 409:
            print("A check is already running; showing its progress.")
        else:
            raise
    except OSError:
        return False
    time.sleep(2)
    while True:
        st = json.loads(urllib.request.urlopen(base + "/status", timeout=10).read())
        sw = st["sweep"]
        print("\r  checked %d, missing %d, found %d, downloads left today %d   " %
              (sw["checked"], sw["missing"], sw["found"], st["downloadsLeftToday"]), end="", flush=True)
        if not sw["running"]:
            print()
            return True
        time.sleep(2)


def main():
    cfg = core.load_config()
    langs = list(cfg["autoLanguages"])
    if ask_extra():
        langs += [l for l in cfg["extraLanguages"] if l not in langs]
    print("Looking for: " + ", ".join(core.LANGUAGES[l]["name"] for l in langs))
    if not via_service(cfg["port"], langs):
        print("(The background service isn't running, so this window does the work.)")
        s = core.Subtitles()

        def progress(t, _it):
            print("\r  checked %(checked)d, missing %(missing)d, found %(found)d   " % t, end="", flush=True)

        s.sweep(langs=langs, progress=progress)
        print()
    print("Done. Videos with nothing to find are listed in the Subtitles tool, where you can make them.")
    if sys.stdin.isatty() and "--no-wait" not in sys.argv:
        input("Press Enter to close.")


if __name__ == "__main__":
    main()

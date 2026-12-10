"""Timeline previews for HomeTunes (10 Dec 2026, media redesign Part 4).

The download sorter (G:\\Storage\\_tools\\sorter, "previews") makes each video's preview sheets next
to it, in Jellyfin's layout:  <video>.trickplay\\320 - 10x10\\0.jpg, 1.jpg, ...
(one picture every 10 seconds, 320 wide, 10 across and 10 down a sheet).

HomeTunes on a TV or phone streams the video from Jellyfin and can't see those files, so this
service hands them out: GET /previews?id=<Jellyfin item id> says what there is, and
GET /previews/sheet?id=...&n=... sends one sheet. The video's path only ever comes from Jellyfin.
"""
import os
import re
import time

INTERVAL_MS = 10000          # the sorter's (and Jellyfin's default) one picture every 10 seconds
_LAYOUT = re.compile(r"^(\d{2,4}) - (\d{1,2})x(\d{1,2})$")
_ID = re.compile(r"^[0-9a-fA-F]{32}$")


def valid_id(vid):
    return bool(vid) and bool(_ID.match(vid))


def sheets_folder(video_path):
    """The video's sheets folder and its layout (width, across, down), or None. The 320-wide one
    if there are several."""
    top = os.path.splitext(video_path)[0] + ".trickplay"
    if not os.path.isdir(top):
        return None
    found = []
    for name in os.listdir(top):
        m = _LAYOUT.match(name)
        if m and os.path.isfile(os.path.join(top, name, "0.jpg")):
            found.append((abs(int(m.group(1)) - 320), int(m.group(1)), int(m.group(2)), int(m.group(3)), name))
    if not found:
        return None
    _, width, across, down, name = sorted(found)[0]
    return os.path.join(top, name), width, across, down


def info(video_path):
    """What HomeTunes needs to cut out a picture, or None when the video has no previews."""
    found = sheets_folder(video_path)
    if not found:
        return None
    folder, width, across, down = found
    count = 0
    while os.path.isfile(os.path.join(folder, "%d.jpg" % count)):
        count += 1
    return {"width": width, "columns": across, "rows": down, "intervalMs": INTERVAL_MS, "sheets": count}


def sheet_path(video_path, n):
    found = sheets_folder(video_path)
    if not found or n < 0:
        return None
    p = os.path.join(found[0], "%d.jpg" % n)
    return p if os.path.isfile(p) else None


class Paths:
    """Each Jellyfin item's file, asked of Jellyfin once and kept for a while."""

    def __init__(self, jf, keep_seconds=3600):
        self.jf, self.keep, self._paths = jf, keep_seconds, {}

    def of(self, vid):
        hit = self._paths.get(vid)
        if hit and time.time() - hit[1] < self.keep:
            return hit[0]
        it = self.jf.item(vid)
        path = (it or {}).get("Path")
        self._paths[vid] = (path, time.time())
        return path

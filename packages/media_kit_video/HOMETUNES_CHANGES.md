# Local changes to media_kit_video

Vendored from https://github.com/media-kit/media-kit (media_kit_video 2.0.1 from pub.dev, MIT licence, see LICENSE; the
`example` folder is left out). All changes are marked `HomeTunes:`.

1. **Black pictures on Windows** (`windows/angle_surface_manager.*`, 24 Dec 2026). `Read()` asks the graphics card to
   copy the finished picture for Flutter and doesn't wait for it. The next `Draw()` could then clear the texture to black
   before the copy had run, and black was shown. `Read()` now marks the copy, and `Draw()` waits for it (100 ms at most)
   before mpv draws. The wait is on the video's own thread, so the app's drawing isn't held up.
2. **Notes for the Playback log** (`windows/draw_notes.h`, `lib/hometunes_draw_notes.dart`): how often a draw had to wait
   (at most one note every 30 s), and any picture handed to Flutter black between two ordinary ones. A few small
   squares of each picture are read back for this.

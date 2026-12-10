# HomeTunes Subtitles (PC service)

Runs on the PC beside Jellyfin. Installed at `C:\HomeTunesSubtitles` (`app\` holds these files).

- Checks the Jellyfin videos (Films, TV Shows, Anime, plus any home-video folders in config.json)
  for English subtitles: new videos every 15 minutes, everything nightly at 03:00 (or on start-up
  if the PC was off).
- Finds missing ones on Open Subtitles through Jellyfin's plugin (free account: 20 a day).
  Exact file matches first; otherwise only a result whose name fits the video.
- Makes English subtitles from the sound with Faster-Whisper-XXL (the engine Subtitle Edit uses),
  on request, one at a time; other languages' sound is translated into English.
- `Check subtitles now.bat`: run it yourself; asks about Polish, Spanish and German.
- `Subtitles tool.bat`: the window listing videos with none found, with Make subtitles.
- Port 8097, home network only; HomeTunes' Audio and subtitles uses it ("Get subtitles").

`secrets.json` (the Jellyfin API key), `state.json` and `log.txt` are never copied here.

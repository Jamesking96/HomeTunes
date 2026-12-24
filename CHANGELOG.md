# HomeTunes change log

What's new in each release. Downloads and the full user guide are on the
[releases page](https://github.com/Jamesking96/HomeTunes/releases); releases before 0.2.20 list
their changes there.

## 0.2.33 (not released yet)

### Digital Books
- The Manga tab is now called **Digital Books**, and comes straight after Audiobooks. Its page in Settings and its
  part of Settings › Servers have the new name too.

## 0.2.32 (not released yet)

### Reading manga and comics
- Tap a volume or chapter to read it, from your server, without waiting for the whole file. **Continue** on
  a series goes back to where you were.
- Read **left to right**, **right to left** or **scrolling down**; each series remembers its own. Long-strip
  chapters scroll by themselves.
- **Zoom** with the − and + buttons, a pinch, a double-tap, or Ctrl and the mouse wheel.
- On the PC: the arrow keys, wheel or a click turn the page, F fills the screen, and **two pages** can sit
  side by side.
- Reaching the last page marks it finished and offers the next one.

## 0.2.31 (not released yet)

### Manga and comics
- A new **Manga** tab on the PC and phone shows the CBZ and CBR files in your Jellyfin server's Books
  library, grouped into series in reading order. Switch it on under **Settings › Servers › Manga & comics**.
- Mark what you've read and pick favourite series.
- On the phone, **Settings** moved from the bar at the bottom to the cog at the top of Home.

## 0.2.30 (not released yet)

### Your data is safer
- **Merging an "Everything" backup** keeps your watched marks, places, favourites and edits for videos,
  and your film collections.
- **Videos you move or rename** keep their place, watched mark and edits. So do ones HomeTunes can't
  see for a while, and ones in a Jellyfin library you untick and tick again.
- **Moving on to the next episode** no longer marks it as watched, or starts it in the wrong place.
- **Everyone's** playlists, likes, places and edits follow files you move, not just the profile in use.
- **Opening HomeTunes twice** brings the open window forward. Two copies could undo each other's changes.
- A data file that's busy when HomeTunes opens is left alone, not replaced.

### Downloads and servers
- Opening HomeTunes without the drive your downloads are on no longer downloads them all again.
- Pausing and resuming, or removing and downloading again, no longer leaves a smaller copy stuck.
- An episode isn't deleted while you're still watching its credits.
- **Sign out on this device** lasts until you press Sync now.
- **Not watched** set on another device shows here too, and an older place no longer replaces a newer one.
- If the server or Wi-Fi drops, HomeTunes tries again from the same place. If the server is still gone it
  says so and keeps your place, instead of counting the video or book as finished.

### Also fixed
- **Find track numbers** works with titles in any alphabet, and leaves numbers that are already there.
- "Toy Story" no longer lists "Toy Story 2"'s subtitles.
- .nfo files that hold two episodes are left alone, and actors' photos are kept when you change the cast.

## 0.2.21 to 0.2.28 (December 2026)

See the [releases page](https://github.com/Jamesking96/HomeTunes/releases).

## 0.2.20 (14 December 2026)

### Music from Jellyfin
- Switch your Jellyfin server on under **Settings › Servers › Music** and its songs join your
  library, with albums, artists and covers, and play straight from the server.
- A song your Subsonic music server also has is shown once. The Subsonic copy is kept as a
  fallback for when Jellyfin can't be reached, and your playlists, likes and history follow
  the song.
- Jellyfin songs can be downloaded, kept offline or kept as temporary copies, like anything else
  from a server.

### Choosing what comes from Jellyfin
- **Libraries…** lists every library your account may open, music and video together, with
  search, a chip for each kind, **New** and **Ticked**, and **Tick all shown** / **Untick all
  shown**. A library added to the server later waits, marked New, until you tick it.
- **Playlists…** lists the playlists your account may see (your own and public ones), each marked
  as songs or videos, with its item count and whether it's public. Same search, chips and New
  marks; nothing is pulled until you tick it. *Ticked playlists start showing in Library and
  Videos in the next update.*
- Music Videos libraries can now be read. Videos from Home videos, Music videos and mixed
  libraries take their library's name as their type, so they get their own button beside Anime,
  TV and Films.

### Faster server reads
- After the first read, HomeTunes asks Jellyfin only for what's new or changed (plus where you
  are in each video), in bigger batches, and reads music and videos side by side. It still reads
  everything once a day.
- Playlists are checked for public / private only when they're new, and all of them once a day.
- Each server card says how long its last read took.
- When the server refuses a request, the card says which one and the server's reason.

### Ratings and details (videos)
- Film and show pages show ratings, tagline, cast and more.
- **Sort › Rating**, plus **Rating** and **Critics** filters.
- **Edit details** changes ratings and details and writes them into the video's .nfo file.
- Missing ratings can be looked up online.

### Look and feel
- **Card size** for Library, Audiobooks and Videos, each set separately and kept per device:
  **Automatic**, or **Extra small** to **Extra large**, where the cards keep their size and a
  wide window fits more across. Change it with the button beside Sort and Filter, or in
  **Settings › Music**, **Audiobooks** and **Videos** (on a TV, there).
- On a PC, Settings pages now fill the window.

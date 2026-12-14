# HomeTunes change log

What's new in each release. Downloads and the full user guide are on the
[releases page](https://github.com/Jamesking96/HomeTunes/releases); releases before 0.2.20 list
their changes there.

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

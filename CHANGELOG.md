# HomeTunes change log

What's new in each release. Downloads and the full user guide are on the
[releases page](https://github.com/Jamesking96/HomeTunes/releases); releases before 0.2.20 list
their changes there.

## 0.2.38 (28 December 2026)

Everything from 0.2.37 and 0.2.38.

### Digital Books: read offline
- **Download** a volume, chapter or issue, or a whole series, from its menu (or the download button on a
  series' page), and read it without the server.
- **Keep offline** for a series: everything in it downloads now, and new volumes download by themselves.
- A **Downloaded** tab shows what's on this device. Covers have a mark for it, and a bar while they download.
- They're on the **Downloads** page with everything else, with the same Wi-Fi only and space settings. As with
  videos, what's downloaded on a device can be read by every profile on it.

### Digital Books: across your devices
- **Finished marks go both ways with Jellyfin:** finish a volume on the phone and it's finished on the PC
  and in Jellyfin too, and the other way round. Marks you already have on either side are kept.
- **Your page follows you** between your own devices, through your Jellyfin server, if it keeps a place for
  books. If it doesn't, each device keeps its own page.
- **Home:** what you're reading is in **Jump back in**, at your page or at the next one in the series.
- **Search** finds manga and comics, by series and by the title or number of a volume, chapter or issue.
- **Add to sidebar** works for a series (PC).

## 0.2.36 (27 December 2026)

Everything from 0.2.35 and 0.2.36.

### Setting up a new device
- **Set up from another device:** in **Settings › Servers** on a new TV, phone or PC. On one that's already
  signed in, choose **Set up a new device**, check both show the same digits, tick what to send, and the new
  one is signed in to your servers. Nothing to type.
- **Profiles** the new device doesn't have are made there, with their name, colour, icon and PIN.
- It works only on your home network, and what's sent is encrypted. The new device gets sign-ins of its own
  for Jellyfin and Audiobookshelf, not your passwords. (A Subsonic server's password is sent, encrypted.)

### Signing in to Jellyfin is quicker
- **Sign in with a code:** a new TV, phone or PC shows six digits, and you approve them on a device that's
  already signed in. No user name or password to type. In **Settings › Servers**, it's in **Add a server** and
  in a Jellyfin server's **⋮** menu.
- **Approve a device…** in the same menu is where you type the digits another device shows. Jellyfin's
  own website (your user picture › **Quick Connect**) works too.
- **Add a server** lists the Jellyfin servers it finds on your home network, so there's no address to type.

### Reading a big Jellyfin library
- Fixed "No answer" while reading a big library, which could leave a new device with nothing in Videos.
  HomeTunes waits longer, asks for less at a time, and reads your videos before your music the first time.
- A password the server turns down is sent once, not over and over.

## 0.2.34 (24 December 2026)

Everything from 0.2.29 to 0.2.34, which weren't released on their own.

### Digital Books: manga and comics
- A new **Digital Books** tab on the PC and phone, straight after Audiobooks, shows the CBZ and CBR files in
  your Jellyfin server's Books library, grouped into series in reading order. Switch it on under
  **Settings › Servers › Digital Books**.
- Tap a volume or chapter to read it, from your server, without waiting for the whole file. **Continue** on
  a series goes back to where you were.
- Read **left to right**, **right to left** or **scrolling down**; each series remembers its own. Long-strip
  chapters scroll by themselves.
- **Zoom** with the − and + buttons, a pinch, a double-tap, or Ctrl and the mouse wheel.
- On the PC: the arrow keys, wheel or a click turn the page, F fills the screen, and **two pages** can sit
  side by side.
- Reaching the last page marks it finished and offers the next one. Mark what you've read yourself too, and
  pick favourite series.
- On the phone, **Settings** moved from the bar at the bottom to the cog at the top of Home.

### Videos on the PC
- Fixed a fault that could make the picture flash black for a moment while a video plays.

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

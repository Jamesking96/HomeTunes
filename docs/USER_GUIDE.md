# HomeTunes: download and user guide

HomeTunes is a music and audiobook player for **your own files**, a bit like Spotify and Audible
but using music you already have. Point it at the folder where your music lives and it builds a
library of artists, albums, songs and audiobooks. You can also stream from your own music server
(Navidrome or another Subsonic server) if you have one.

It runs on **Android phones**, **Android TVs** (Google TV, from version 0.2.0) and **Windows PCs**.
There's no iPhone or Mac download.

![The HomeTunes Home screen on a Windows PC, showing Continue listening, Shuffle all, Liked Songs and Recently added albums](images/home-pc.jpg)

---

## 1. Which file do I download?

Go to the [Releases page](https://github.com/Jamesking96/HomeTunes/releases). The newest version is
marked **Latest**. Under **Assets**, pick the file for your device:

| Your device | Download | What it is |
| --- | --- | --- |
| Android phone or tablet | `HomeTunes-<version>-android.apk` | The phone app |
| Android TV / Google TV | `HomeTunes-<version>-android.apk` | The same file: on a TV it opens with screens made for the remote |
| Windows PC (recommended) | `HomeTunes-Setup-<version>.exe` | Installer: adds HomeTunes to the Start menu |
| Windows PC (no install) | `HomeTunes-<version>-windows.zip` | A folder you can run from anywhere, even a USB stick |

Ignore the two "Source code" files. They're the code for developers, not the app.

**Checking a download (optional):** the release page ends with a **Checksums (SHA-256)** list, also
attached as `HomeTunes-<version>-SHA256SUMS.txt`. On Windows, open PowerShell in your Downloads
folder and run `Get-FileHash HomeTunes-Setup-<version>.exe` (use the name of the file you
downloaded). The long code it prints should match that file's line in the list (capital or small
letters don't matter). If it doesn't, delete the file and download it again.

---

## 2. Installing on an Android phone

1. **On the phone**, open the Releases page in your browser and tap the `.apk` file to download it.
   (Or download it on a PC and copy it to the phone's Downloads folder.)
2. When it finishes, tap the download (in the browser's downloads or the **Files** app).
3. The first time, Android asks whether to allow installing apps from this source. Tap
   **Settings**, turn on **Allow from this source**, then go back.
4. Tap **Install**. If Google Play Protect says the app is from an unknown developer, tap
   **More details › Install anyway**. HomeTunes isn't on the Play Store, so this is expected.
5. Open HomeTunes. When it asks to access **music and audio**, tap **Allow**. Without this it
   can't see your music.

**Coming from 0.1.20 or earlier:** version 0.1.21 is signed with HomeTunes' own key instead of a
temporary one, so Android won't install it over an older version (it says the app conflicts
with an existing one). This happens only once:
1. In the old version, go to **Settings › Backup & restore**, export a backup and save the file in
   **Downloads**.
2. Uninstall HomeTunes, then install the new `.apk`.
3. Open it, go to **Settings › Backup & restore › Import backup…**, pick the file and choose
   **Replace**.
4. If you use a music server, type its password again in **Settings › Servers**.

After that, every update installs over the top as normal.

**Updating:** go to **Settings › About › Check for updates** (from version 0.1.23). If there's a
newer version, tap **Update…** then **Open download page** to go to it in your browser: download
the `.apk` and open it to install over the top. (Or download the newer `.apk` from the Releases
page yourself.) Don't uninstall first: your library, playlists, places in books and settings are
all kept.

### On an Android TV (Google TV)

The TV uses the same `.apk` as a phone. A TV's browser usually can't download it, so bring it over
on a USB stick:

1. On a PC, download the `.apk` from the Releases page and copy it onto a USB stick.
2. On the TV, install a file manager app from the Google Play Store (any one that can open files on
   a USB drive), then plug in the stick.
3. Open the `.apk` in the file manager. The first time, the TV asks whether that app may install
   apps: turn it on, go back and open the file again, then choose **Install**.
4. HomeTunes appears with the TV's other apps. Open it and allow access to **music and audio**.

To update, copy the newer `.apk` to the stick and open it the same way: it installs over the top
and keeps everything. If you have the phone app, a backup (see section 6) is the quickest way to
bring your server details and playlists across without typing them on the TV.

---

## 3. Installing on a Windows PC

### With the installer (recommended)
1. Download `HomeTunes-Setup-<version>.exe` and open it.
2. If Windows shows **"Windows protected your PC"**, click **More info › Run anyway**. The app
   isn't signed with a paid certificate, so Windows doesn't recognise it yet.
3. Follow the steps. No administrator password is needed; it installs just for you unless you
   choose otherwise. You can tick **Create a desktop shortcut** if you want one.
4. Start HomeTunes from the Start menu.

**Updating:** from version 0.1.23, go to **Settings › About › Check for updates**. If there's a
newer version, click **Update…** and then **Update**: HomeTunes downloads it, checks the file,
closes, updates itself and opens again. (Or run the newer installer yourself.) Your library and
settings are kept.
**Uninstalling:** Windows Settings › Apps › HomeTunes › Uninstall. This removes the program only:
your library, playlists and settings stay on the PC, so reinstalling picks up where you left off.

### Without installing (zip)
1. Download `HomeTunes-<version>-windows.zip`.
2. Right-click it › **Extract All…**, and choose where to put the folder.
3. Open the folder and double-click `hometunes.exe`. Keep all the files together; the app needs
   them.

A copy run from the zip can tell you when there's a new version, but can't update itself: it
opens the download page instead.

---

## 4. First steps

### Add your music
1. The Home screen says **No music yet**. Tap **Add music**, which opens **Settings › Folders &
   scanning**, then tap **Add folder** under **Music folders**.
2. Choose the folder where your music is kept. HomeTunes reads the details (artist, album, cover
   art…) from your files. The progress shows at the bottom of the screen.
3. Add more folders the same way. After adding new music to a folder, press **Rescan**. There is
   also a quick rescan button (the circling arrow) at the top of **Your Library** and
   **Audiobooks**; it checks all your music and audiobook folders at once.
4. Each folder has an options button (sliders icon). It opens **Folder options**, where you can
   **Rescan this folder** on its own, and under **File types** untick any kind of file you don't
   want from that folder (say, WAV copies). Unticked types disappear from your library at once;
   nothing is deleted, and ticking them again brings them back. Audiobook folders have the same
   options.

HomeTunes plays MP3, FLAC, M4A/AAC, OGG, Opus, WAV and M4B files. It never changes, moves or
deletes your music files.

### Audiobooks
Audiobooks appear in the **Books** tab (called **Audiobooks** on a PC). HomeTunes spots them by their genre (such as
"Audiobook"), `.m4b` files, or a folder called something like "Audiobooks". To make a whole folder
count as books, go to **Settings › Folders & scanning** (or **Settings › Audiobooks**) and use **Add audiobook folder**. Books remember where
you got to, and **Continue listening** on the Home screen picks up where you left off.

The tab has sub-tabs like the Library and Videos: **Series** (a card for each series, then the
books that aren't in one), **All**, **In progress**,
**Not started**, **Finished** and **Favourites**. Each one has its own box to filter by title,
author, narrator or series, a **Filter** button (author, narrator, series, genre or decade), a
sort menu, and **All** / **Favourites** chips with counts, just like the Library's tabs. Each
sub-tab remembers its own choices while you look at the others.

Click a series card (or **See the … series** on a book's page) to open the series: its books in
order, how many you've finished, and **Continue** to carry on with the next one. The heart makes
it a favourite (favourite series show at the top of **Favourites**, which **Favourite
audiobooks** in the sidebar opens), and the bookmark button adds the series to the sidebar.
**Mark all as finished** does the whole series at once. Right-click a series card (press and
hold on a phone) for the same choices.

**Edit series** (on the series page, or in its menu) changes the whole series at once: its
name, the author of every book, a description, and its books. Drag the books into the right
order (they're numbered 1, 2, 3… when you save), press **✕** to take one out, or **Add books…**
to put others in. Like editing a book, your files aren't changed. **Change picture** picks an
image file or one of the series' book covers for its card and page.

If something lands in the wrong place, a song's menu has **Move to Books**, and a book's page has
**Move to Music…**. While a book plays, Now Playing has skip back and forward buttons, a speed
button, **Chapters** and **Bookmarks** (and a button to bookmark the spot you're at). Skip
lengths, speed for new books and book cover shape are in **Settings › Audiobooks**.

### Videos
Go to **Settings › Folders & scanning** (or **Settings › Videos**) and use **Add video folder**.
HomeTunes plays MP4, MKV, WebM, AVI, MOV and most other video files, and shows them in the
**Videos** tab. Folders named like `TV`, `Anime` or `Films` become categories, the folder under
them becomes a collection (a series or a set of films), and `Season 1` folders and `S01E02`-style
file names give seasons and episodes. **Rescan videos** looks again after you add files; each video
folder has the same **Folder options** as a music folder. On a phone, HomeTunes asks for "Photos
and videos" access when you add a video folder.

A song with a video of the same name beside it (for example `Song.m4a` and `Song.mp4`) is a
**music video**: Now Playing shows it in place of the cover. **Settings › Music** can turn music
videos off, or keep the cover until you press the video button.

**Shuffle a series:** on a collection's page, **Shuffle** plays its episodes in a random order
(each once; next, previous and Up next follow the shuffle, and it stops at the end). The shuffle
button on a season's heading (or **Shuffle Season 2** in its right-click menu) shuffles just that
season. To choose which seasons the page's Shuffle uses, click the ⚙ beside it (**Seasons in the
shuffle**) and tick or untick them; HomeTunes remembers the choice for that collection. Normal
seasons are in to start with; Specials, seasons marked special and Extras are out until you tick
them. While shuffling, the player says so ("Shuffling Season 2 · 3 of 10"); the × on that label
stops shuffling and carries on in the usual order.

### Your own servers (optional)
If you run a music server such as Navidrome, go to **Settings › Servers**, choose **Add a server**,
pick **Subsonic** as the kind, enter its address (for example `http://192.168.1.20:4533`), your
username and password, then **Connect**. It becomes your **main music server**: its songs show a
small cloud icon and mix in with your own files. Audiobooks on it show in the Books tab too (turn
its switch off in the **Audiobooks** section to keep them out).

The Servers page has a section each for **Music**, **Audiobooks**, **Videos** and **Digital Books**, and you can add
as many servers as you like: Subsonic, Jellyfin, Plex, Emby, Audiobookshelf, or a HomeTunes
server. A server that has several kinds shows in each of their sections, with a switch in each to
use it for that kind. **Test connection** checks the server is there and what it is (and, for
Jellyfin and Audiobookshelf, that your user name and password work). Music and audiobooks play from **one Subsonic
server at a time**; to switch to another Subsonic server you've added, use its **⋮** menu ›
**Make this the main music server**. **Kinds of server** at the bottom of the page shows what
works now.

**Videos from Jellyfin.** Add your Jellyfin server under **Videos** (for example
`http://192.168.0.10:8096`; servers found on your home network are listed to choose from), sign in
with a code or your Jellyfin user name and password, and leave its switch on.
HomeTunes signs in and its films and series show in the **Videos** tab alongside your own, with
their seasons, episodes and pictures. They play straight from the server; if a device can't play
a file as it is, HomeTunes asks the server for a copy it can play. Where you stop, and what you've
watched, is kept the same in HomeTunes and Jellyfin's own apps, both ways. The server's card says
how many videos it has, when it was last read and how long that took; its **⋮** menu has **Sync now**,
**Libraries…**, **Playlists…** and **Sign out on this device** (it stays signed out until you press
**Sync now**). When the server is off, its videos still
show but won't play until it's back. Audiobooks from Jellyfin are coming later.

**Setting up a new device from one you already use.** With both on the same home network:
1. On the new device, open **Settings › Servers** and choose **Set up from another device**.
2. On the one that's signed in, open **Settings › Servers**, choose **Set up a new device**, then pick
   the new one from the list.
3. Check both screens show the same six digits and choose **They match** on both. If they're different, stop.
4. Tick the servers and profiles to send and choose **Send**.

The new device is signed in to your servers, and profiles it doesn't have are made with their name,
colour, icon and PIN. Playlists and edits aren't sent: use a backup for those. Jellyfin and
Audiobookshelf give it a sign-in of its own, so your password isn't copied; a Subsonic server needs
the password, which is sent encrypted. **Audiobookshelf:** if HomeTunes isn't opened on the new
device for about a month, its sign-in may run out and it needs setting up again. If you're setting up
a PC, Windows may ask whether HomeTunes may use the network: choose **Allow**.

**Signing in with a code.** Instead of typing your password on each device, choose **Sign in with a
code** when you add your Jellyfin server (or in its **⋮** menu). The device shows six digits. On a
device that's already signed in, open **Settings › Servers**, the Jellyfin server's **⋮** menu,
**Approve a device…**, and type them in; or use Jellyfin's website (your user picture › **Quick
Connect**). The new device signs in by itself as the same user. Only approve a code you can see on
your own device. With profiles on, each person signs in with a code of their own. Quick Connect has
to be on in Jellyfin's dashboard (it is unless someone switched it off).

**Music from Jellyfin.** Switch the same Jellyfin server on under **Music** too, and its songs join
your library with their albums, artists and covers, and play straight from the server. If your
Subsonic music server has the same song, it's shown once (the Jellyfin copy), and the other copy
is used when Jellyfin can't be reached.

**Manga and comics from Jellyfin.** Switch the same Jellyfin server on under **Digital Books**, and the
CBZ and CBR files in its Books libraries show in the **Digital Books** tab on a PC or phone (not on a TV).
Other kinds of book, such as EPUB and PDF, don't show yet. How to read them is under
[Everyday use](#5-everyday-use).

**Choosing libraries.** A Jellyfin server's **Libraries…** lists every library your account may
open, music and video together, with a search box and a chip for each kind (Films, TV shows,
Music, Music videos, Home videos, Mixed), plus **New** and **Ticked**. Untick a library to leave
it out; **Tick all shown** / **Untick all shown** change everything the chips and search are
showing. A library added to the server later waits there, marked **New**, until you tick it.
Videos from a Home videos, Music videos or mixed library take the library's name as their type,
so they get their own button beside Anime, TV and Films.

**Choosing playlists.** **Playlists…** lists the playlists your Jellyfin account may see: your own,
and ones made public on the server. Each says whether it holds songs or videos, how many items,
and whether it's public. Tick the ones HomeTunes should pull; nothing is pulled until you tick it,
and playlists made on the server later are marked **New**. (Ticked playlists start showing in
Library and Videos in the next update.) To make a playlist on the server: in Jellyfin's web app,
choose **⋯ › Add to playlist › New playlist** on a song, album, film or episode (one kind per
playlist); to let other accounts see it, open the playlist's **⋯ › Edit** and tick **Allow public
access**.

**Reading the servers is quicker** after the first time: HomeTunes keeps what it read and asks
only for what's new or changed (plus where you are in each video), and reads music and videos
side by side. Once a day it reads everything again, to be sure.
If a video opens but stands still (a frozen picture, or an "Error decoding audio." in the
Playback log), HomeTunes gives it 15 seconds and then switches to the server's converted copy by
itself, carrying on from the same place; a converted copy always knows its full length, so you can
skip about in it.

**Audiobooks from Audiobookshelf.** Add your Audiobookshelf server under **Audiobooks** (for
example `http://192.168.0.10:13378`, with your Audiobookshelf user name and password) and leave
its switch on. HomeTunes signs in and its books show in the **Books** tab alongside your own, with
their author, narrator, series, description, chapters and cover. They play straight from the
server. Where you are in a book is kept the same in HomeTunes and in Audiobookshelf's own apps
(web and phone), both ways, and so is **Mark as finished**: whichever was used last wins. If the
server is off when you listen, your place is sent the next time HomeTunes reads it. The server's
card says how many books it has and when it was last read; its **⋮** menu has **Sync now**,
**Libraries…** (to leave a library out) and **Sign out on this device**. Its books can be
downloaded, kept offline and saved as temporary copies like anything else from a server (always
as the original file: Audiobookshelf doesn't make smaller copies). Podcasts on Audiobookshelf
aren't shown.

**What's streamed and what's yours.** Anything from a server has a small cloud mark on its card
(a cloud with a tick once it's downloaded). When a tab has things from more than one place, its
filter button's **Show only** sheet has a **Source** choice: **On this device**, **Streamed** or
**Downloaded**.

**Downloading from your servers.** Anything streamed from a server can be downloaded so it plays
without the server (on a train, or with the server off). Open its menu (**⋮**, right-click, or
press and hold) and choose **Download…**; HomeTunes asks which copy you want each time: the
**original file**, or a **smaller copy** the server makes as it downloads (720p, say, for a video,
or 192 kbit/s for music), with roughly how much space each takes. Songs, albums, audiobooks,
playlists, Liked Songs, videos, whole collections, single seasons, and manga and comics can all be
downloaded, and so can whatever you've ticked in select mode. (Audiobooks and comics are always the
original, so there's no copy to choose.) The same menu then has **Stop downloading** or
**Remove download**.
A smaller copy of a video comes from the server in short pieces, one after another, so its bar
shows exactly how far it has got (on the video, its collection and its Carry on card), it only
counts as downloaded once every piece has arrived, and if it's stopped part-way (paused, the app
closed, the connection lost) it carries on from where it got to. A smaller copy is never taller
than the video itself, so for an old, small video the 1080p and 720p copies are the same size.
- **Keep offline…** (albums, audiobooks, playlists, Liked Songs, collections, seasons and comic series)
  downloads everything in it now, and anything added to it later by itself. **Stop keeping
  offline** asks whether to keep what it downloaded.
- **Download next episodes:** while you watch a series from a server, the next two episodes
  download, and each is removed again once you've watched it.
- **Remove downloaded videos once watched** (Settings > Downloads, off to start
  with): a film or episode you downloaded is removed when you finish watching it, to free the
  space. One you'd already watched before downloading it stays until you watch it again. If it
  was part of something kept offline, it isn't downloaded again.
- **Make it mine…** copies a downloaded song or video into one of your own folders, tidily named,
  so it's one of your own files from then on (and where you got to in a video comes with it).
- **Save to my audiobooks…** (an audiobook's ⋮ or right-click menu, or the download button on its
  page) keeps a book from your server as your own files. Pick one of your audiobook folders;
  HomeTunes downloads whatever isn't here yet (the book's page shows how far it's got), then
  copies the whole book into `Author / Series / 1 - Title`, with its cover and a `metadata.json`
  holding the title, author, narrator, series, description and chapters, so any other audiobook
  app reads it too. Where you'd got to comes with it. The downloads it used are removed, and the
  server still has the book. Select several books to save them all. On a TV it's in the book's
  options.
- The **Downloads** page (in the sidebar, at the top of Your Library › Playlists, or Settings >
  Downloads > See downloads) opens over whatever you were looking at, so **Back** takes you back
  there. It shows what's downloading, what's kept offline and
  everything downloaded, with pause, carry on, try again and remove, and how much space it takes.
- **Settings > Downloads:** where downloads go (HomeTunes' own data folder unless you
  pick another: choose the **Download folder** row; once you've picked one, the same row offers
  going back to HomeTunes' own, and a folder HomeTunes can't save in is turned down with a
  message), how much space they may take, how many next episodes to download and which copy.
  On a phone or TV also **Download over Wi-Fi only** (on to start with) and **Keep downloading in
  the background** (on: Keep offline and next episodes carry on while HomeTunes isn't on screen,
  with a notification; off: they wait until you come back).
- Backups remember what's kept offline and these settings, not the downloaded files themselves.

**In the app, too:** the **Downloads** and **Temporary copies** sections of **Settings > Servers**
each start with a short note on how to use them and where they're used, worded for the device
you're on (hold OK on a TV, right-click on a PC, press and hold on a phone).

**Download or Keep offline?** (Also in the app: **Settings > Downloads > Download or
Keep offline?**, or the Downloads page's ⋮ menu.)
- **Download** copies exactly what you chose onto this device, as it is now: one song or
  episode, or a whole album, playlist, season, collection or comic series. It then plays without the server.
  Anything the server adds to it later isn't downloaded.
- **Keep offline** is for an album, playlist, Liked Songs, audiobook, collection, season or comic series.
  Everything in it downloads now, and anything added to it later downloads by itself, so it
  stays complete. Remove one thing from it and that one is skipped from then on. Stop keeping it
  offline and you choose whether to keep what it downloaded.
- Both stay until you remove them (episodes downloaded ahead go once watched), and both ask which
  copy you want. **Temporary copies** (below) are different again: saved as you stream, and
  cleared away by themselves.

**Seeing a download's progress.** While a video downloads, a thin bar along the top of its
picture fills up; a collection (or series) shows one bar for everything of it that's
downloading. The bar is your highlight colour while downloading and grey while waiting its
turn. **Download queue** (Settings > Downloads, or the queue button on the Downloads
page) lists everything on its way, numbered in the order it'll download (two at a time), each
with its bar, with pause, carry on, try again and stop. On a TV it's on the Downloads page
(Queue).

**Temporary copies.** If you'd like what you stream to play again without the server, but don't
want to manage downloads, turn on **Settings > Downloads > Temporary copies > Save a copy while
streaming**. Anything from a server then plays straight away and is saved in the background as
it plays; next time it plays from this device. A temporary copy is cleared away by itself a
while after you've finished it (watched to the end, played through, or the audiobook finished):
choose **Delete after** 1, 3, 7 or 30 days, or turn on **Don't delete automatically** to keep
them until you clear them. They have their own space (**Space for temporary copies**, 10 GB to
start with): when it's full, the copies you finished longest ago go first. **Clear now**
removes them all. Temporary copies show a small clock on their mark, count as **Downloaded** in
the Source filter, and have their own section on the Downloads page. **Keep this copy** in a
temporary copy's menu turns it into an ordinary download, which is never cleared by itself.

If you type an address without `http://` or `https://`, HomeTunes tries a secure (https)
connection first. If the server is on the internet and only answers over plain http, HomeTunes
asks before using it, because your sign-in could then be read on the way. Addresses on your home
network (and Tailscale addresses) connect without asking.

---

## 5. Everyday use

The main sections are **Home**, **Search**, **Library**, **Books**, **Digital Books**, **Videos** and
**Settings**. On a phone they're tabs along the bottom (Digital Books is just **Digital** there), and
Settings is the cog at the top of **Home**. On a PC they're down the left-hand side, where Library is
called **Your Library** and Books is called **Audiobooks**, with **Liked Songs**, **Favourite
audiobooks**, **Favourite videos** and your playlists underneath. Drag the sidebar's right-hand
edge to make it wider or narrower; the **☰** button at its top (or a double-click on the edge)
folds it down to icons and opens it again.

**Card size:** Albums, Artists (as a grid), Audiobooks and every Videos tab have a card-size button
beside Sort and Filter: **Automatic** (the cards grow to fill each row, up to 8 across) or **Extra
small** to **Extra large**, where the cards keep their size and a bigger window fits more across.
On a phone the sizes follow its screen: from 5 across (Extra small) to 1 (Extra large) when it's
upright, and more of the same size when it's on its side.
Library, Audiobooks and Videos each keep their own, and each device keeps its own. The same choice
is in **Settings › Music**, **Audiobooks** and **Videos** (on a TV, there).

**Quick links:** you can add your own shortcuts to the sidebar, under the favourites. Click the
bookmark button at the top of an album, artist, audiobook, playlist, video collection or Digital
Books series, or right-click an album, audiobook, playlist, collection, video or Digital Books series and choose **Add to sidebar**
(this works on the playlists in the sidebar too). To take one off,
right-click it in the sidebar and choose **Remove from sidebar** (or click the bookmark button
again). Quick links only show on a computer, where there's a sidebar.

- **Home:** **Jump back in** at the top shows what you were last doing, newest first: videos,
  audiobooks, manga and comics you're part-way through, and the albums, playlists and artists you last played. The
  round play button on each carries on (or plays it again); tap the card itself to open it. Below
  are quick tiles (Shuffle all, Liked Songs, favourites, your playlists) and a section each for
  **Music**, **Audiobooks** and **Videos** (recently added, your favourites, and **Up next**: the
  next episode of a series you're watching). **See all** opens that tab. To clear the music
  you've played from Jump back in, use **Settings › Playback › Forget recently played music**.
- **Play something:** tap a song, album, playlist or book. The player bar at the bottom shows
  what's playing; tap it for the full **Now Playing** screen.

  ![The Now Playing screen on a PC, with the album cover, play controls and the lyrics panel](images/now-playing-pc.jpg)

  Under the controls are buttons for the **equaliser**, **lyrics** and the **queue** (what's
  playing next, which you can reorder). The queue slides in from the side over whatever you're
  looking at; tap outside it, swipe it away or press its ✕ to close it.
- **Lyrics:** HomeTunes shows a song's lyrics when it can find them (in the file, a `.lrc` file
  next to it, your music server, or online). Timed lyrics scroll along with the song.
- **Going online:** HomeTunes can look up missing covers, song details and lyrics online. Each
  can be switched off in **Settings › Online lookups**; only names (artist, album, song) are sent.
  If HomeTunes can't reach the internet when it opens, it tells you which features won't work
  and you can carry on. When you use one of those features later, it checks again; if you're
  still offline you get the same message (with **Try anyway** in case it's wrong).
- **On a phone:** swipe the player left or right to skip. The music keeps playing with the screen
  locked, and you can control it from the lock screen, the notification or headphone buttons.
- **On a PC:** your keyboard's media keys work.
- **Artist pages:** click an album to see its songs right underneath (click it again to close
  them). Right-click it (press and hold on a phone) and choose **Open album page** for the full
  page. On a PC, moving the mouse over any album cover shows a play button to play it straight
  away.
- **Artist pictures:** an artist shows their first album's cover until you choose something
  else. Click the round picture on their page (or the picture button beside Play and Shuffle),
  or right-click an artist anywhere (press and hold on a phone) and choose **Change picture…**:
  pick an image file, one of their album covers, or go back to the automatic picture.
- **Search:** finds songs, artists, albums, books, chapters, manga and comics, videos and video
  collections. Every word you type must match.
- **Playlists and favourites:** make playlists in **Library**, like songs with the heart, and
  heart whole albums or books. Library tabs have filters and sorting, including **Favourites**.
  Every sort menu (Library, Audiobooks and Videos) also has **Ascending** and **Descending**,
  with what they mean for that sort, e.g. **A to Z** / **Z to A** or **Oldest first** /
  **Newest first**. Picking another sort starts it in its usual direction.
  On the **Artists** tab, the button beside the filter switches between a list and a grid of
  round pictures; HomeTunes remembers which you chose.
  Each list in the filter (artist, album, genre, author, collection and so on) has a search box
  at the top: type part of a name to find it, and press Enter to pick the first match.
- **Playlist icons:** a playlist shows its first song's cover until you give it its own. On the
  playlist's page, click its picture (or choose **⋮ › Change icon…**). Then pick an icon and a
  colour, or **Choose a picture…** from your files. **Use the first song's cover** goes back.
  The icon shows in your Library, on Home and in the sidebar's quick links.
- **Menus:** right-click (PC) or press and hold (phone) on an album or book for quick actions:
  **Edit details…**, **Choose cover…**, **Add to favourites** and **Details…** (where it came
  from). A song's menu has **Go to album**, **Go to artist**, **Edit details…**, **Lyrics** and
  **Details…**, among others.
- **Copying titles:** drag across the big title at the top of an album, artist, playlist, book,
  collection or video page (or on Now Playing) and copy it with Ctrl+C or a right-click. Songs,
  albums, books, videos and collections also have **Copy title** in their right-click menu.
- **Selecting several:** right-click (or press and hold) and choose **Select**, then tap others to
  tick them. On a PC, hold **Shift** and click to tick everything between the last one you
  clicked and this one; this works for songs, albums, books, videos, episodes and collections,
  and a Shift + click also starts selecting on its own. Press **Esc** (or the ✕ on the bar) to
  stop selecting.
- **Fix wrong details:** use **Edit details**. Select several albums or books to edit them together.
  Your changes are kept by HomeTunes and don't touch the files, unless you choose to save
  them into the files in **Settings › Your edits**.
  When you edit one song and change its album name or album artist, only that song moves; tick
  **Also update the other songs on "…"** if you want to rename the whole album instead. A
  changed year, genre or cover offers the same box, already ticked.
- **Equaliser:** in **Settings › Playback** or the button on Now Playing. Pick a preset or make
  your own. Audiobooks can use their own preset automatically.
- **Sleep timer:** the moon button next to the play controls stops playback after a set time or at the end of the chapter or song.
  Videos have one too: the moon in the video player's buttons (and in the bottom bar while a
  video plays) pauses the video after a set time or at the end of the video, so the next episode
  doesn't start. Options, including a length for videos, are in **Settings › Sleep timer**.
- **Volume:** click the speaker icon beside any volume slider to mute; click it again to go back
  to the volume you had. The slider is in the player bar on a PC, under the play controls on Now Playing (with the
  cover or the lyrics showing), and the speaker button in the phone's mini player, which opens a
  small slider.
- **Volume boost:** if something's too quiet even at full volume, turn on **Settings › Playback ›
  Volume boost** and choose how far the volume can go, up to 500% (five times as loud), like
  VLC. Every volume slider (music, audiobooks and videos) then goes past 100% up to that; past
  100% is louder than normal. It's off (100%) to start with; very high volumes can make loud
  parts crackle, so turn it down if they do.
- **Volume percentage:** while you change the volume (dragging the slider, scrolling over it or
  pressing mute), a small bubble above the slider shows how loud it is, e.g. **65%**. It goes
  a second after you stop. Turn it off with **Settings › Playback › Show the volume
  percentage**.
- **Always on top (PC):** click the pin button to keep HomeTunes in front of your other windows,
  handy for a video in a corner while you work. Click it again to turn it off. It's at the right
  end of the player bar along the bottom (beside the tabs in a narrow window), at the top of Now
  Playing and the Details pages, and in the top corner of a full-screen video or music video. A
  filled pin means it's on, and HomeTunes remembers it next time.
- **Digital Books (manga and comics):** each cover in the **Digital Books** tab is a series; tap it for its
  volumes, chapters or issues, and tap one to read it, or **Continue** to go back to your page.
  - **Turning pages:** swipe or tap the sides on a phone; on a PC use the arrow keys, the mouse wheel or
    click the sides. Tap or click the middle to show or hide the buttons.
  - **Direction:** the **⇄** button chooses left to right, right to left (most manga) or scrolling down.
    Each series remembers its own. Long-strip chapters scroll by themselves.
  - **Zoom:** the **−** and **+** buttons at the bottom (press the percentage to go back to normal), a
    pinch or a double-tap, or Ctrl and the mouse wheel on a PC.
  - **On a PC**, **F** fills the screen, and the open-book button shows two pages side by side.
  - The last page marks it finished and offers the next one.
  - **On all your devices:** finished marks go to your Jellyfin server and come back from it, so what you
    finish on the phone is finished on the PC and in Jellyfin. Your page goes along too, between devices
    with HomeTunes 0.2.38 or later, if your server keeps a place for books. Other devices show it after their next read of the server (**↻** at
    the top of the tab reads it now); opening a book checks for a newer page first. Without the server,
    marks are kept and sent later.
  - **Reading offline:** right-click a volume or a series (press and hold on a phone) and choose **Download**,
    or use the download button on a series' page. **Keep offline** for a series also downloads whatever is
    added to it later. The **Downloaded** tab shows what's on this device, and a cloud with a tick marks
    it. Remove them in the same menus or on the **Downloads** page.
- **Videos:** the **Videos** tab has **Collections**, **All videos** and **Favourites**. When your
  videos are of more than one type, a row of tabs underneath (**All**, **Anime**, **TV Shows**,
  **Films** and any other type) shows just that type in all three; HomeTunes remembers the one you
  chose until it's closed. (The TV has the same choice as buttons.) With **All** chosen, the
  Collections tab lists every collection in one run, without type headings. Tap a film or a
  show to open its page; tap a folder of home videos to see them underneath. Right-click any of
  them (press and hold on a phone) for **Edit collection…**, **Change poster…** and more. A video
  carries on where you stopped, and the next episode starts after a short countdown.
  - **A film's page** shows its picture and poster, year, length, genres, description and
    subtitles, with **Play** (or **Continue from 1:12:05** and **Start over**), watched, favourite,
    **Details**, **Edit details** and **Change poster**, then the film collections it's in, its
    parts and its extras. Two films with the same name (say *Dune* from 1984 and 2021) are listed
    separately, told apart by year, then by folder.
  - **The picture behind a film's or show's page** is its background. Put a wide picture named
    `backdrop.jpg` or `fanart.jpg` (`background.jpg` and `art.jpg` work too) in the film's or show's
    folder, or next to a film as `Film name-backdrop.jpg`; from a Jellyfin server, it's the
    background the server has. **Change background** on the page (or in its ⋮ menu) sets one in
    HomeTunes instead, from a file, a frame of the video or a search. With neither, HomeTunes uses a
    picture from the video.
  - **Moving and scaling a picture:** on a PC or phone, after you choose a poster, a background or a
    video's picture, you can place it before it's set. Drag it to move it, and scroll, pinch or use
    the slider to scale it; the arrow keys and **+** / **-** work too. The frame shows what will be
    kept. For a poster, pick a **Tall**, **Square** or **Wide** frame; make the picture smaller than the
    frame to keep all of it. A background's frame is the shape of the top of the page in your window.
    **Start again** puts it back as it came, and **Cancel** changes nothing.
  - **A background for Jellyfin too:** for a film or show from a Jellyfin server, tick **Use it on
    (your server) too** under the picture, and Jellyfin's own apps and your other devices show it as
    well. For a background you chose earlier, open **Change background** and pick **Use this
    background on (your server) too**. Jellyfin keeps its own backgrounds, after yours; **Use the
    automatic picture** takes yours off again, on the device you sent it from. Your Jellyfin user
    needs to be an administrator.
  - **A show's page** shows its poster, years, how many seasons and episodes, genres and how much
    you've watched, with **Continue S2 E3 from 12:40** (or **Play**), **Shuffle** and the rest.
    Under it, each season is a card with its own poster, a watched bar and ▶ on the season you're
    up to; pick one to list its episodes underneath. Season posters come from your Jellyfin server,
    or from a picture beside the show named `season01-poster.jpg` (`season-specials-poster.jpg`
    for specials), or `poster.jpg` / `folder.jpg` inside the season's folder. On a TV the seasons
    are tabs, and the picture shows the season's poster.
  - **Timeline previews:** dragging along a video's progress bar shows a small picture from that
    point when the video has previews made for it. They're made on the PC that runs your servers
    and work on every device; until a video has them, just the time is shown (no more black box).
  - **Watching:** the player has skip buttons, **previous / next video**, speed, and a subtitles
    button for choosing audio and subtitle tracks (remembered for each collection). **Subtitle
    size** (Settings › Videos, and on a TV in the player's **Audio & subtitles**) makes subtitles
    smaller or bigger: Small, Normal, Large, Larger or Largest, for every video; Settings › Videos
    shows a small example picture with subtitles at the size you pick. A round
    **Enlarge** button sits in the top corner of the picture (**Shrink** once it's enlarged, and
    **Leave full screen** in full screen); **Full screen** is in the bottom corner with the other
    controls. On a phone, turning it sideways while a video plays goes full screen by itself, and
    turning it upright comes back (with the phone's auto-rotate on; music videos do it too).
    **Settings › Videos › Turn the phone for full screen** switches that off, and **When turning goes
    full screen** can have it work while the video is paused too. It never happens without a video open.
    The phone's timeline sits in its own strip above the buttons, so it's easy to grab.
    The same buttons are below the video too, with more. On a PC, Space, the arrow keys, F and Esc work, and the mouse wheel over
    any progress bar skips 5 seconds.
  - **Ratings and details:** film and show pages show their ratings (yours, the critics' and the
    audience's), tagline, cast and other details. **Sort › Rating** and the **Rating** and **Critics**
    filters use them; **Edit details** changes them and writes them into the video's .nfo file, and
    HomeTunes can look up missing ratings online (**Settings › Online lookups**).
  - **Genres:** each video and collection can have several genres ("Comedy, Drama"). They come
    from your Jellyfin server, a video's .nfo files or its tags, and an episode with none takes its
    series' genres. For a series or film with none at all, HomeTunes looks the genres up on TVmaze,
    AniList or iTunes (turn this off in **Settings › Online lookups › Find video genres online**).
    Change them in **Edit details** or **Edit collection** (type them with commas between, or press
    the 🔍 beside the box to look them up). The **Filter** button can show one genre, and **Sort ›
    Genre** lists collections and videos under each of their genres.
  - **Music video and lyrics together:** on a PC, press **Lyrics** on Now Playing while the music video
    shows and you get both: side by side, or the video on top in a narrow window. It works with the video
    enlarged and in a small window too, and in full screen, where the lyrics go over the right of the
    picture (the **Lyrics** button is with the other controls).
  - **Music videos in full screen** show the song's title, a progress bar, skip back / forward,
    previous / play / next, the volume (on a big screen) and **Leave full screen**, like a normal
    video. Tap or move the mouse to bring them back. On a PC, Space plays or pauses, the arrow
    keys skip, and Esc or F leaves.
  - **While a video plays** the bottom bar shows it; tap its title to go back to it. Your media
    keys and the phone notification control it. Starting a video pauses your music, and starting
    music pauses the video.
  - **Tidying up:** **Edit details** works on one video or several (right-click › **Select**).
    Emptying a box (a video's collection, a song's album) keeps it empty; the ↶ beside a box puts
    back just that detail from the file. A film with no collection stands on its own, and episodes
    with none are listed under **No collection**; songs with no album under **No album**.
    Right-click a season's card (or heading) to select all of it, mark it watched, or give it a
    title (**Season 1 – Offline News**). Pictures can be changed with **Change picture…**: an image
    file, a frame from the video, or a search online.
  - **Special seasons:** right-click a season's card (or heading) and choose **Mark as special…** to give
    it a title such as **OVA** or **Movies**. Pick one from the list or type your own (it's kept
    for next time). A special season shows a **Special** badge and is listed after the normal
    seasons. Playing on and **Up next** go past it, but you can still play it yourself. To undo,
    right-click it and choose **Not special any more**. Edit the list of titles in **Settings ›
    Videos › Special season titles**.
  - **Details…** (in a video's or a collection's right-click menu, under the video player and the
    ⓘ on a collection's page) shows where the file is, where each detail came from (its file or
    folder name, an .nfo file, or your edit), and what's inside the file: its picture size and
    frame rate, each sound track and subtitle with its language, and its chapters.
  - **Settings › Videos** has the skip lengths, speed and the videos' equaliser.
    **Settings › Appearance › Video player** changes the player's buttons (colour, size, and a
    glow or circles behind them so they're easy to see on any scene).
- **Updates:** HomeTunes looks for a new version each time it opens and shows a notice with an **Update…**
  button if there is one. Check any time in **Settings › About › Check for updates**, where
  there's also a switch to turn the automatic check off.
- **What's new:** the first time HomeTunes opens after an update, it shows what changed, taken
  from the release pages: everything since the version you had, newest first (it needs the
  internet; if it can't connect, **Open release page** shows the same list in your browser). To
  see it again, go to **Settings › About › What's new in this version**.
- **Colours:** **Settings › Appearance** has three ready-made themes (Default, Midnight and Forest)
  and **Your own**, where you pick a highlight colour and a background colour. Tap a theme and
  the whole app changes straight away. Your choice is included in backups.
  Under **Advanced** you can make as many themes of your own as you like, choosing every colour
  (background, panels, raised panels, text, grey text, highlight, slider track and play button),
  including light themes with dark text. HomeTunes warns you if something would be hard to read.
  Each of your themes has **Edit** and **Delete** buttons (Delete is also inside the theme editor),
  and its **⋮** menu can also **Duplicate…** it.
  **Reset to default colours** puts "Your own" back to how it started (with Undo). **Advanced**
  also has **Text size** and **Corners** (from square to extra round).
  On a PC, **Shrink to fit small windows** (on to start with) makes buttons, text and pictures a
  little smaller when you make the window small, so more fits; turn it off to keep them full size.
  On a video's page in a small window, the video comes first. It takes more of the page, and the
  title, details and buttons under it shrink a little more (never below three quarters of their
  usual size, so they stay easy to read and click).
  On **Now Playing** in a small window: if a music video is showing, the page becomes just the
  video, with the play buttons over it like the video player (the down arrow at the top left
  closes Now Playing). With no video, the cover fades away as the window gets shorter and the
  play buttons get smaller so they still fit. The window can't be made smaller than 480 × 420.
  In any colour picker you can also type or paste a colour code such as `#FF7A59` into
  **Colour code** (the paste button beside it pastes straight in).
- **Sharing themes with friends:** a saved theme's **⋮ › Share…** (or **Share these colours**
  under Your own) shows a theme code: **Copy code** and paste it into a message, or **Save as
  file…** and send the file. Your friend goes to **Settings › Appearance › Import a theme**,
  pastes the code (the whole message is fine) or chooses **Open a file…**, sees the theme, and
  taps **Add and use**. Only the theme's name and colours are shared.
- **Licences:** HomeTunes is free and open source under the MIT License. **Settings › About ›
  Licences** lists it and the licences of everything it's built with.
- **Notices:** the messages that pop up at the bottom of the screen have a **✕** to close them
  straight away (beside **Undo** when there is one). Otherwise they close by themselves, after
  15 seconds at most.
- **Settings search:** type in the box at the top of Settings to find any option. The Settings
  tabs are in A–Z order; **Folders & scanning** has your music, audiobook and video folders.

### On a TV with the remote

On a TV, HomeTunes has its own screens, made to be used from the sofa with just the remote:

- **Moving about:** the arrows move the highlight and **OK** opens or plays what's highlighted.
  **Back** goes back. Press **←** at the left edge of a screen to open the menu (Home, Music,
  Audiobooks, Videos, Search, Settings and what's playing). In a list under tabs, **Back** goes up
  a row at a time first: in Videos, from the videos to the type row (All · Anime · TV…), then to the
  tabs (Collections, All videos…), then to the menu; on a show's page, from its episodes to its
  season tabs, then back a page.
- **Leaving HomeTunes:** when there's nowhere left to go back to, **Back** shows "Press Back
  again to leave HomeTunes" at the bottom; press it again within a few seconds to leave (music
  keeps playing). Otherwise the message goes and you stay.
- **Options:** **hold OK** on a song, album, artist, playlist, audiobook, series, video or
  collection for everything you can do with it (play next, add to a playlist, edit its details…).
  On a video anywhere but its show's page, **Go to** *the show* opens the show's page on that
  video's season, with the video highlighted.
- **Posters and pictures:** **hold OK** on a collection and choose **Change poster**, or on a video
  and choose **Change picture**. **Search online** finds posters and stills on TVmaze, AniList and
  Wikipedia and shows them as big tiles: move to one and press OK to use it (**Search for another
  name** if the name didn't find the right show). **Choose a picture file** uses a picture on the TV
  or a USB stick. Once you've chosen one, **Use the automatic poster** goes back. A poster you choose
  shows instead of the server's own too. (Picking a frame from the video is only on a PC or phone.)
- **Sounds:** moving around and pressing OK or Back make the TV's own soft sounds. Turn them off in
  **Settings › Appearance › Sounds on the TV**.
- **Long lists:** in Music, Audiobooks and Videos, press **→** at the right edge to jump through the
  list by letter (A–Z).
- **Videos by type:** under the Videos tabs is a row **All · Anime · TV · Films** (and any other kind
  your libraries name). Rest on one, or press OK, to see just that type, in whichever tab you're on.
  The type comes from the folder a video is in, or for a Jellyfin server from its library ("Anime",
  "Shows" or "TV Shows" for TV, "Movies" or "Films"). **Filter**, at the end of that row, narrows it
  down by **Watched** (not started, in progress, watched), **Genre** and **Source** (on this device,
  streamed or downloaded); **Clear filters** puts it back. **Sort** also has **Most episodes** and
  **Not watched first**, and **Reverse the order** turns any sort round.
- **Shuffle:** on a collection's page, **Shuffle** (beside Play) plays it in a random order.
  **More options** has **Shuffle Season 2** (the season tab showing) and **Seasons in the
  shuffle**: OK on a season puts it in or takes it out, then **Shuffle now**. While a video plays
  shuffled, the top says so; **Stop shuffling** in the player's options goes back to the usual order.
- **Videos:** press any button to bring up the controls. On the progress bar, **← →** move a marker
  through the video (with a picture of that moment) and OK jumps there. **Hold OK** on the bar, or
  on a video anywhere, for **Watch from the beginning**. The remote's play / pause and next buttons
  work whenever a video is playing. **Back** puts the marker away, then hides the controls
  (playing or paused), and only then leaves the video.
- **Typing:** search and every box you type in use an on-screen keyboard: move to a letter and press
  OK. **Shift** gives capitals and **#+=** symbols and accents; **Done** finishes. A keyboard
  plugged into the TV types too.
  - **Suggested words** show in a row over the keys as you type: press **↑** from the top row of
    letters and OK on one to put it in (it finishes the word you're typing, with a space after).
    After a space they're the words that usually come next ("the lion " → "king"). They come from
    your library's names and titles, and from words you've typed before on this TV; in Search,
    from everything in the library.
  - **The keyboard suits the box:** a name or title gets a capital at the start of each word by
    itself, a description a capital at the start of each sentence (press **Shift** first for a small
    letter instead); **Genre**, **Artist**, **Album**, **Author**, **Category** and the like suggest
    the whole names already in your library; **Year**, **Season** and **Episode** open on a number
    pad (**#+=** for other keys); a **server address** suggests the addresses of servers you've set
    up. A password, user name or code box suggests nothing, and nothing typed in it is remembered.
- **Settings:** the pages are listed on the left and the one you're on shows beside it. Press **→**
  to go into it. OK flips a switch or opens a list of choices.
- **TV mode** is chosen automatically. To change it, go to **Settings › Appearance › TV mode**
  (**Automatic**, **On** or **Off**). On a PC, turning it on shows the TV screens, which you can use
  with the keyboard's arrows and Enter.

---

## 6. Moving to a new device, and backups

**Settings › Backup & restore** saves everything HomeTunes keeps (folders, playlists, likes,
favourites, your edits, places in books and videos, video pictures and season titles,
bookmarks, equaliser and settings) into one `.htbackup`
file. Restore it on another phone or PC to carry it all across, then point HomeTunes at the music
folders on that device. Use **Export backup…** to make the file and **Import backup…** to restore
it. When restoring you choose **Replace** (this device's HomeTunes data becomes the backup's) or
**Merge** (the backup's playlists, likes, edits and video places are added to what's already there).

Your music server password is **never** put in the backup file, so it can't be read by anyone who
gets hold of the file. After restoring on a new device, type it in once under **Settings ›
Servers**. (Restoring on the same device, with the same server, keeps it.)

On Android, HomeTunes doesn't use Google's automatic app backup. When you move to a new phone,
use a HomeTunes backup file as described above.

---

## 7. If something goes wrong

- **No music shows up on the phone:** check HomeTunes may access music. Android Settings ›
  Apps › HomeTunes › Permissions › **Music and audio** › Allow. Then **Rescan**.
- **Some songs are missing:** make sure their folder is listed in **Settings › Folders & scanning**, then
  press **Rescan**.
- **Playback stops or behaves oddly:** open **Settings › About › Playback log**, tap **Copy**, and
  send it along with a description of what happened.
- **A video or music video stutters:** the Playback log also notes, for each video, its size and
  format, how your device is decoding it, and (only when something goes wrong) how many
  pictures were dropped and whether it had to wait for the file. Play the video until it
  stutters, then copy the log the same way.
- **Old videos (DivX, XviD, often .avi files from the 2000s) on a TV or phone:** the TV's or
  phone's video chip can't show these properly (sound but a black picture, a frozen picture, or
  nothing at all). For a video from your server, HomeTunes asks the server for a converted copy
  instead, which every TV plays smoothly; it knows the format beforehand, and notices any other
  video that doesn't play properly within a few seconds (no picture, or the picture's clock jumping
  about by itself) and switches it the same way, from the same place. A video file on the device
  itself (or one downloaded as the original) is decoded by HomeTunes and drawn by the app, as VLC
  does; on some TVs (such as the Sony BRAVIA 4K UR3) that picture comes out scrambled, so download
  old videos as a smaller copy there. The Playback log says when any of this happens.
- **A video still shows a black picture on the phone** (but you can hear it): turn off **Settings ›
  Videos › Smoother video on phones** and open the video again. That setting shows the picture
  straight from the phone's video chip, which is smoother, but a few unusual video formats can't
  be shown that way.
- **Windows won't start the app:** if you used the zip, make sure you extracted it first (don't run
  it from inside the zip).

The version you're running is shown in **Settings › About**.

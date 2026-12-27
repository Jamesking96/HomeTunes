// The list of Settings pages, and the index that Settings search looks through.
//
// SettingsScreen uses [SettingsPage] to draw its list of pages, and [searchSettings] for the
// search box. Each [SettingInfo] id must match a SettingTarget on that page so a search result
// can scroll to it; test/settings_test.dart checks this. When you add a setting, add it here.
import 'package:flutter/material.dart';

/// The pages Settings is split into, in the order they're listed: alphabetical by title (the
/// user's choice, 29 Sep; test/settings_test.dart checks it stays that way). The code names stay
/// as they were (`library` is shown as "Folders & scanning") so links from other screens and
/// saved searches keep working.
enum SettingsPage {
  about('About', 'Version, updates and where your data is kept', Icons.info_outline),
  appearance('Appearance', 'Colour themes, text size, corners and the video player', Icons.palette_outlined),
  audiobooks('Audiobooks', 'Book folders, skipping, speed and covers', Icons.menu_book_outlined),
  backup('Backup & restore', 'Move everything to another device', Icons.settings_backup_restore),
  // 24 Dec 2026, with the Digital Books tab.
  comics('Digital Books', 'Manga and comics: reading, card size, and where they come from',
      Icons.collections_bookmark_outlined),
  // 0.2.8 (the user, 2 Nov: "Downloads as it's own tab in the settings"); it was part of Servers.
  downloads('Downloads', 'Where downloads go, their space, next episodes and temporary copies',
      Icons.download_for_offline_outlined),
  library('Folders & scanning', 'Music and audiobook folders, and rescanning', Icons.folder_outlined),
  music('Music', 'Listening to music: card size, music videos', Icons.music_note_outlined),
  // 0.2.18 (the user, 15 Nov: "a new tab with standard notification settings").
  notifications('Notifications', 'Which messages show, how and for how long', Icons.notifications_outlined),
  onlineLookups('Online lookups', 'Covers, song details and lyrics', Icons.travel_explore),
  playback('Playback', 'Equaliser, gapless playback and even volume', Icons.graphic_eq),
  // 0.2.13 (Profiles plan, phase 1).
  profiles('Profiles', 'Share HomeTunes: everyone keeps their own places, playlists and look',
      Icons.people_outline),
  server('Servers', 'Stream music, audiobooks, videos and manga from your own servers', Icons.dns_outlined),
  sleepTimer('Sleep timer', 'Timer lengths and fading out', Icons.bedtime_outlined),
  videos('Videos', 'Skipping, speed, equaliser, video folders and picture shapes', Icons.movie_outlined),
  edits('Your edits', 'Save your changes into the music files', Icons.edit_note);

  /// Name shown in the list and as the page heading.
  final String title;
  /// One-line description under the title in the list.
  final String summary;
  final IconData icon;
  const SettingsPage(this.title, this.summary, this.icon);

  /// Looks a page up by its code name (e.g. 'library'), as sent by AppNav.openSettings.
  /// Null if there's no such page.
  static SettingsPage? byName(String name) {
    for (final p in values) {
      if (p.name == name) return p;
    }
    return null;
  }
}

/// One setting that search can find. [id] matches a [SettingTarget] on its page.
class SettingInfo {
  final String id;
  /// The page the setting lives on.
  final SettingsPage page;
  /// The setting's name as shown in the search results.
  final String title;

  /// Other words people might type to find it.
  final String words;
  const SettingInfo(this.id, this.page, this.title, [this.words = '']);
}

/// Every setting that's always shown on its page. (Settings that only appear
/// in some situations aren't listed.)
const settingsCatalog = <SettingInfo>[
  SettingInfo('music-folders', SettingsPage.library, 'Music folders', 'add folder rescan scan location library'),
  // 0.2.18: when the servers are read, and the notices.
  SettingInfo('sync-every', SettingsPage.server, 'Read the servers', 'sync how often every minutes hour refresh update scan jellyfin audiobookshelf'),
  SettingInfo('sync-on-open', SettingsPage.server, 'Read when HomeTunes opens', 'sync start open startup launch'),
  SettingInfo('sync-pause-watching', SettingsPage.server, 'Wait while a video plays', 'sync pause hold watching stutter'),
  SettingInfo('sync-wifi-only', SettingsPage.server, 'Only on Wi-Fi', 'sync mobile data cellular network wifi'),
  SettingInfo('notice-popups', SettingsPage.notifications, 'Messages at the bottom', 'notices notifications snackbar popup toast messages'),
  SettingInfo('notice-serverCard', SettingsPage.notifications, 'Reading a server', 'notices server sync card progress scanning'),
  SettingInfo('notice-updates', SettingsPage.notifications, 'Update available', 'notices new version update'),
  SettingInfo('notice-whatsNew', SettingsPage.notifications, 'What\'s new', 'notices changes after update release notes'),
  SettingInfo('notice-offline', SettingsPage.notifications, 'No internet', 'notices offline connection warning'),
  SettingInfo('notice-downloads', SettingsPage.notifications, 'Download messages', 'notices downloads saved books background'),
  SettingInfo('notice-seconds', SettingsPage.notifications, 'How long messages stay up', 'notices seconds time length duration'),
  SettingInfo('notice-card-place', SettingsPage.notifications, 'Where the server card sits', 'notices server card corner top bottom place'),
  SettingInfo('notice-errors', SettingsPage.notifications, 'Problems always show', 'notices errors couldn\'t failed problems'),
  SettingInfo('library-book-folders', SettingsPage.library, 'Audiobook folders', 'add folder books location scan rescan library'),
  SettingInfo('library-video-folders', SettingsPage.library, 'Video folders', 'add folder videos films movies mp4 mkv location scan rescan folder options file types formats'),
  SettingInfo('gapless', SettingsPage.playback, 'Gapless playback', 'gap silence live album mix'),
  SettingInfo('equaliser', SettingsPage.playback, 'Equaliser', 'equalizer eq bass treble presets sound tone'),
  SettingInfo('swipe-to-skip', SettingsPage.playback, 'Swipe gestures', 'swipe gesture next previous song audiobook phone touch'),
  SettingInfo('library-card-size', SettingsPage.music, 'Card size (Your Library)', 'card size grid albums artists bigger smaller how many per row columns tiles'),
  SettingInfo('books-card-size', SettingsPage.audiobooks, 'Card size (Audiobooks)', 'card size grid books series bigger smaller how many per row columns tiles'),
  SettingInfo('videos-card-size', SettingsPage.videos, 'Card size (Videos)', 'card size grid videos films shows bigger smaller how many per row columns tiles'),
  SettingInfo('comics-card-size', SettingsPage.comics, 'Card size (Digital Books)', 'card size grid manga comics covers bigger smaller how many per row columns tiles'),
  SettingInfo('comics-two-pages', SettingsPage.comics, 'Two pages side by side', 'manga comics reader double spread book facing'),
  SettingInfo('comics-server', SettingsPage.server, 'Digital Books server', 'jellyfin manga comics books library cbz cbr read'),
  SettingInfo('music-videos', SettingsPage.music, 'Show music videos', 'music video mp4 film clip picture now playing cover youtube'),
  SettingInfo('music-video-autoplay', SettingsPage.music, 'Play music videos automatically',
      'music video auto play autoplay start automatically cover button'),
  SettingInfo('recently-played', SettingsPage.playback, 'Forget recently played music', 'history recent jump back in home clear played'),
  SettingInfo('volume-boost', SettingsPage.playback, 'Volume boost',
      'louder loud amplify boost 200 300 400 500 percent vlc quiet volume'),
  SettingInfo('volume-percent', SettingsPage.playback, 'Show the volume percentage',
      'volume percent percentage number level bubble slider how loud'),
  SettingInfo('replaygain', SettingsPage.playback, 'Even out volume (ReplayGain)', 'loudness loud quiet level normalise normalize'),
  SettingInfo('sleep-button', SettingsPage.sleepTimer, 'Show sleep timer button', 'moon'),
  SettingInfo('sleep-music', SettingsPage.sleepTimer, 'Timer length for music', 'sleep minutes end of song'),
  SettingInfo('sleep-books', SettingsPage.sleepTimer, 'Timer length for books', 'sleep minutes end of chapter audiobook'),
  SettingInfo('sleep-videos', SettingsPage.sleepTimer, 'Timer length for videos', 'sleep minutes end of video film episode'),
  SettingInfo('sleep-fade', SettingsPage.sleepTimer, 'Fade out before pausing', 'sleep volume'),
  SettingInfo('book-folders', SettingsPage.audiobooks, 'Audiobook folders', 'add folder books location'),
  SettingInfo('book-genres', SettingsPage.audiobooks, 'Genres that mean "audiobook"', 'genre spoken word'),
  SettingInfo('skip-back', SettingsPage.audiobooks, 'Skip back', 'rewind seconds'),
  SettingInfo('skip-forward', SettingsPage.audiobooks, 'Skip forward', 'fast forward seconds'),
  SettingInfo('book-speed', SettingsPage.audiobooks, 'Speed for new books', 'playback speed faster slower'),
  SettingInfo('rewind-resume', SettingsPage.audiobooks, 'Rewind a little when resuming', 'resume pause'),
  SettingInfo('book-eq', SettingsPage.audiobooks, 'Separate equaliser for audiobooks', 'equalizer eq spoken word sound'),
  SettingInfo('book-covers', SettingsPage.audiobooks, 'Book cover shape', 'square tall portrait'),
  SettingInfo('online-covers', SettingsPage.onlineLookups, 'Find missing covers online', 'album art artwork musicbrainz cover art archive'),
  SettingInfo('online-details', SettingsPage.onlineLookups, 'Find missing song details online', 'year genre track number musicbrainz tags'),
  SettingInfo('online-lyrics', SettingsPage.onlineLookups, 'Find lyrics online', 'lrclib words'),
  SettingInfo('online-video-art', SettingsPage.onlineLookups, 'Find video pictures online',
      'poster thumbnail tvmaze anilist wikipedia videos collection'),
  SettingInfo('online-video-genres', SettingsPage.onlineLookups, 'Find video genres online',
      'genre category tvmaze anilist itunes videos collection series film anime'),
  SettingInfo('online-video-ratings', SettingsPage.onlineLookups, 'Find video ratings online',
      'rating score imdb rotten tomatoes critics tvmaze anilist omdb videos film series anime'),
  SettingInfo('online-omdb-key', SettingsPage.onlineLookups, 'OMDb key', 'omdb api key imdb rating films'),
  SettingInfo('video-skip-back', SettingsPage.videos, 'Skip back (videos)', 'rewind seconds video keys'),
  SettingInfo('video-skip-forward', SettingsPage.videos, 'Skip forward (videos)', 'fast forward seconds video keys'),
  SettingInfo('video-speed', SettingsPage.videos, 'Video speed', 'playback speed faster slower videos'),
  SettingInfo('video-rewind', SettingsPage.videos, 'Rewind a little when carrying on', 'resume videos'),
  SettingInfo('video-seek-preview', SettingsPage.videos, 'Preview when moving through a video',
      'seek preview thumbnail scrub progress bar hover drag picture frame'),
  SettingInfo('video-turn', SettingsPage.videos, 'Turn the phone for full screen',
      'rotate rotation landscape sideways horizontal orientation fullscreen auto turn phone'),
  SettingInfo('video-turn-when', SettingsPage.videos, 'When turning goes full screen',
      'rotate landscape sideways horizontal fullscreen paused playing always'),
  SettingInfo('video-subtitle-size', SettingsPage.videos, 'Subtitle size',
      'subtitles captions text bigger smaller larger font size read'),
  SettingInfo('video-skip-intros', SettingsPage.videos, 'Skip intros',
      'skip intro opening theme song op button automatically auto netflix'),
  SettingInfo('video-skip-recaps', SettingsPage.videos, 'Skip recaps', 'skip recap previously on summary'),
  SettingInfo('video-auto-skip-wait', SettingsPage.videos, 'Skip automatically after',
      'auto skip intro seconds wait delay how long'),
  SettingInfo('video-auto-skip-first', SettingsPage.videos, 'Skip automatically on the first episode',
      'auto skip intro first episode theme'),
  SettingInfo('video-next-at-credits', SettingsPage.videos, 'Next episode as the credits start',
      'credits ending outro ed next episode watch credits netflix up next'),
  SettingInfo('video-next-plays-itself', SettingsPage.videos, 'Play the next episode by itself',
      'autoplay auto play next episode binge countdown'),
  SettingInfo('video-next-countdown', SettingsPage.videos, 'Next episode countdown', 'countdown seconds up next autoplay'),
  SettingInfo('video-languages', SettingsPage.videos, 'Languages (Anime, TV, Films)',
      'language languages audio sound dub dubbed japanese english subtitles subs forced captions anime tv films default track'),
  SettingInfo('video-direct', SettingsPage.videos, 'Smoother video on phones',
      'stutter lag laggy choppy smooth hardware video chip drawing black picture videos'),
  SettingInfo('video-trim-edge', SettingsPage.videos, 'Trim the edge of the picture',
      'green line bar stripe bottom edge stretched pixels picture video chip crop trim'),
  SettingInfo('video-eq', SettingsPage.videos, 'Separate equaliser for videos', 'equalizer eq sound videos'),
  SettingInfo('video-folders', SettingsPage.videos, 'Video folders', 'add folder videos films movies location folder options rescan file types formats'),
  SettingInfo('special-season-titles', SettingsPage.videos, 'Special season titles',
      'special specials season ova movies extras bonus title mark seasons'),
  SettingInfo('video-nfo', SettingsPage.videos, 'Save edits into .nfo files', 'nfo kodi jellyfin plex details videos'),
  SettingInfo('video-shape', SettingsPage.videos, 'Video picture shape', 'look tall square wide thumbnail videos'),
  SettingInfo('collection-shape', SettingsPage.videos, 'Collection poster shape', 'look tall square wide poster collections'),
  // Profiles (0.2.13).
  // (Add a profile only shows with profiles on, so it isn't listed; these words find the page.)
  SettingInfo('profiles-on', SettingsPage.profiles, 'Use profiles',
      'profiles profile people family users accounts who is listening switch share person add new'),
  SettingInfo('add-server', SettingsPage.server, 'Add a server', 'new connection jellyfin plex emby audiobookshelf hometunes test sign in code quick connect approve device find'),
  SettingInfo('setup-from-device', SettingsPage.server, 'Set up from another device', 'new sign in copy servers profiles phone tv pc transfer'),
  SettingInfo('setup-new-device', SettingsPage.server, 'Set up a new device', 'sign in send copy servers profiles phone tv pc transfer'),
  SettingInfo('server', SettingsPage.server, 'Music servers', 'subsonic navidrome stream password username connect sync main'),
  SettingInfo('server-books', SettingsPage.server, 'Audiobook servers', 'audiobooks from the music server books stream audiobookshelf'),
  SettingInfo('video-server', SettingsPage.server, 'Video servers', 'videos films movies tv stream'),
  // Downloads (0.2.3).
  SettingInfo('downloads', SettingsPage.downloads, 'Downloads', 'download offline keep offline see downloads remove'),
  SettingInfo('downloads-queue', SettingsPage.downloads, 'Download queue', 'downloads queue waiting progress order list'),
  SettingInfo('downloads-help', SettingsPage.downloads, 'Download or Keep offline?', 'downloads keep offline difference help explain what'),
  SettingInfo('downloads-folder', SettingsPage.downloads, 'Download folder', 'downloads where location move change'),
  SettingInfo('downloads-limit', SettingsPage.downloads, 'Space for downloads', 'downloads storage limit size gb full'),
  SettingInfo('downloads-ahead', SettingsPage.downloads, 'Download next episodes', 'downloads ahead episodes series offline'),
  SettingInfo('downloads-remove-watched', SettingsPage.downloads, 'Remove downloaded videos once watched',
      'downloads delete remove watched finished films movies episodes space free'),
  // Temporary copies (0.2.4).
  SettingInfo('temp-save', SettingsPage.downloads, 'Save a copy while streaming', 'temporary copies cache stream offline replay'),
  SettingInfo('temp-days', SettingsPage.downloads, 'Delete temporary copies after', 'temporary copies auto delete days watched finished'),
  SettingInfo('temp-keep', SettingsPage.downloads, 'Don\'t delete temporary copies automatically', 'temporary copies auto delete off keep'),
  SettingInfo('temp-limit', SettingsPage.downloads, 'Space for temporary copies', 'temporary copies storage limit size gb cache'),
  SettingInfo('temp-clear', SettingsPage.downloads, 'Clear temporary copies now', 'temporary copies clear delete cache'),
  SettingInfo('write-tags', SettingsPage.edits, 'Save edits into music files', 'write tags metadata'),
  SettingInfo('write-backup', SettingsPage.edits, 'Back up each file first', 'copy original'),
  SettingInfo('backup-export', SettingsPage.backup, 'Export backup', 'save backup file move'),
  SettingInfo('backup-import', SettingsPage.backup, 'Import backup', 'restore backup file'),
  SettingInfo('backup-covers', SettingsPage.backup, 'Include cover images from music files', 'art backup size'),
  SettingInfo('theme', SettingsPage.appearance, 'Colour theme', 'color colour colours theme dark look style midnight forest default'),
  SettingInfo('theme-custom', SettingsPage.appearance, 'Your own colours', 'custom color colour highlight accent background theme create hex code share'),
  SettingInfo('theme-advanced', SettingsPage.appearance, 'Advanced themes',
      'every colour color light theme saved new edit text panels play button hex code share export import friend file'),
  SettingInfo('text-size', SettingsPage.appearance, 'Text size', 'font bigger smaller larger read'),
  SettingInfo('corners', SettingsPage.appearance, 'Corners', 'rounded round square shape'),
  SettingInfo('scale-with-window', SettingsPage.appearance, 'Shrink to fit small windows',
      'scale scaling zoom window size small smaller resize buttons widgets fit'),
  SettingInfo('tv-mode', SettingsPage.appearance, 'TV mode',
      'tv television android tv google tv remote arrow keys d-pad sofa big screen layout'),
  SettingInfo('tv-sounds', SettingsPage.appearance, 'Sounds on the TV',
      'sound sounds effects click beep noise navigation remote tv quiet silent mute'),
  SettingInfo('video-player-preview', SettingsPage.appearance, 'Video player look', 'video player controls buttons appearance theme preview'),
  SettingInfo('video-button-colour', SettingsPage.appearance, 'Video player button colour', 'video controls buttons colour color icons'),
  SettingInfo('video-button-size', SettingsPage.appearance, 'Video player button size', 'video controls buttons size bigger smaller'),
  SettingInfo('video-button-backing', SettingsPage.appearance, 'Behind the video player buttons', 'video controls buttons hard to see black dark bright contrast shadow glow circles readable visible'),
  SettingInfo('video-seek-colour', SettingsPage.appearance, 'Video progress bar colour', 'video seek bar progress colour color timeline'),
  SettingInfo('version', SettingsPage.about, 'Version', 'app number'),
  SettingInfo('updates', SettingsPage.about, 'Check for updates', 'update upgrade new version download install latest release'),
  SettingInfo('update-auto', SettingsPage.about, 'Check for updates automatically', 'update start open startup notify new version'),
  SettingInfo('whats-new', SettingsPage.about, 'What\'s new in this version', 'changes release notes changelog latest new features'),
  SettingInfo('playback-log', SettingsPage.about, 'Playback log', 'diagnostics problem stops stopped debug report'),
  SettingInfo('licences', SettingsPage.about, 'Licences',
      'licence license mit open source copyright legal third party lgpl mpv ffmpeg credits'),
  SettingInfo('data-folder', SettingsPage.about, 'Where HomeTunes keeps its data', 'data folder location files'),
];

/// Settings whose name, page or extra words contain every word typed.
List<SettingInfo> searchSettings(String query) {
  // Split what was typed into lower-case words; an empty box gives no results (not all of them).
  final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return const [];
  return [
    // Every word must appear somewhere (in any order), and part-words count: "gap" finds
    // "Gapless".
    for (final s in settingsCatalog)
      if (words.every('${s.title} ${s.page.title} ${s.words}'.toLowerCase().contains)) s,
  ];
}

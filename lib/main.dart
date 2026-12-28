// The app's starting point.
// main() opens the storage folder, creates every shared "model" (library, playlists, listening
// places, bookmarks, lyrics, player), loads their saved JSON files, links them together, starts
// the system media controls and then hands everything to Flutter through a MultiProvider.
// Screens further down the tree reach these models with context.watch / select / read.
// Order matters here: the models must be loaded before the UI appears, and the player must exist
// before the media controls (notification, lock screen, Windows media keys) can be connected.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_win/audio_service_win.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:desktop_multi_window/desktop_multi_window.dart' show WindowController;
import 'package:media_kit/media_kit.dart';
import 'package:path/path.dart' as p;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import 'services/app_licences.dart';
import 'services/device_kind.dart';
import 'services/download_engine.dart';
import 'services/engine/engines.dart' show VideoBuffer;
import 'services/internet_check.dart';
import 'services/media_session.dart';
import 'services/network_kind.dart';
import 'services/playback_log.dart';
import 'services/storage.dart';
import 'services/video_drawing.dart' show logVideoDrawing, setVideoEdgeTrim;
import 'services/video_genre_lookup.dart';
import 'services/video_rating_lookup.dart';
import 'services/video_thumbnails.dart';
import 'state/bookmarks_model.dart';
import 'state/comics_model.dart';
import 'state/downloads_model.dart';
import 'state/equalizer_model.dart';
import 'state/library_model.dart';
import 'state/listening_model.dart';
import 'state/lyrics_model.dart';
import 'state/now_watching.dart';
import 'state/play_history.dart';
import 'state/profile_session.dart';
import 'state/profiles_model.dart';
import 'state/typed_words.dart';
import 'ui/profiles/whos_listening.dart';
import 'state/player_model.dart';
import 'state/playlists_model.dart';
import 'state/selection_model.dart';
import 'state/server_books.dart';
import 'state/server_comics.dart';
import 'state/server_music.dart';
import 'state/server_playlists.dart';
import 'state/server_videos.dart';
import 'state/servers_model.dart';
import 'state/sleep_timer.dart';
import 'state/update_model.dart';
import 'state/video_library_model.dart';
import 'state/video_sleep_timer.dart';
import 'state/song_id_follower.dart';
import 'state/custom_art_store.dart' show picturesChanged;
import 'ui/nav.dart';
import 'state/popout_controller.dart';
import 'ui/popout/popout_app.dart';
import 'ui/screens/settings/appearance_settings.dart';
import 'ui/screens/settings/update_ui.dart';
import 'ui/screens/settings/whats_new_ui.dart';
import 'ui/shell.dart';
import 'ui/start_screen.dart';
import 'ui/theme.dart';
import 'ui/tv/tv_focus.dart';
import 'ui/tv/tv_nav.dart' show TvNavMap;
import 'ui/tv/tv_shell.dart' show AppHome;
import 'ui/widgets/notices.dart';
import 'ui/widgets/offline_warning.dart';
import 'ui/widgets/server_progress_notice.dart';
import 'ui/widgets/window_scale.dart';
import 'ui/library_providers.dart';
import 'state/settings/settings_groups.dart' as prefs;

/// Starts HomeTunes: sets up storage and the models, then shows the app.
Future<void> main() async {
  // Both of these must run before any plugin or media_kit Player is used.
  WidgetsFlutterBinding.ensureInitialized();
  // The pop-out player's own window (Part 9, 19 Dec 2026): desktop_multi_window starts a second
  // engine running this same main(), with the pop-out's details as its arguments.
  if (Platform.isWindows) {
    try {
      final me = await WindowController.fromCurrentEngine();
      final start = PopoutStart.decode(me.arguments);
      if (start != null) {
        MediaKit.ensureInitialized();
        runApp(PopoutApp(start: start));
        return;
      }
    } catch (_) {
      // Not made by desktop_multi_window (tests, other platforms): the usual app.
    }
  }
  // Something to look at at once (0.2.12; 0.2.13: the user's picture, on the PC too), the same
  // as Android's launch window, while the files below are read; the app replaces it when they're
  // ready. Before, the TV's window stayed white until then (~3.5 s).
  runApp(const StartScreen());
  // A picture file may have changed (a new cover, artist or series picture, playlist picture):
  // drop Flutter's cached copies so the new one shows (refactor phase 3: the models only say so).
  picturesChanged = () => PaintingBinding.instance.imageCache.clear();
  MediaKit.ensureInitialized();
  // The audio engine's LGPL notice for Settings › About › Licences (0.1.31).
  registerAppLicences();

  // 1. Open the data folder and create the models (nothing is read from disk yet).
  final storage = await Storage.open();
  // 0.2.12 buffered streamed videos on disk here; since 0.2.13+140 they're buffered in memory
  // (engines.dart VideoBuffer), so anything left behind is deleted, in the background.
  unawaited(() async {
    try {
      final buffer = Directory(p.join((await getTemporaryDirectory()).path, 'video-buffer'));
      VideoBuffer.cacheDir = buffer.path;
      if (await buffer.exists()) await buffer.delete(recursive: true);
    } catch (e) {
      debugPrint('HomeTunes: the old video buffer folder could not be emptied ($e)');
    }
  }());
  await PlaybackLog.attach(storage.root.path);
  PlaybackLog.add('HomeTunes started');
  logVideoDrawing();
  // Android TV / Google TV (0.2.0): asked once, before any screen is built.
  if (await DeviceKind.detect()) PlaybackLog.add('Running on a TV');
  await TvNavMap.load(); // the remote's connections (tv_nav.dart)
  // Whose things these are (Profiles plan): the person's own files are saved through
  // profile.storage, the shared ones through storage. With profiles off both are the data
  // folder. With them on, the last profile used opens and "Who's listening?" asks (phase 1).
  final profiles = ProfilesModel(storage);
  try {
    await profiles.load();
  } catch (e) {
    debugPrint('HomeTunes: loading profiles failed: $e');
  }
  final ProfileSession profile = profiles.session;
  final library = LibraryModel(storage, personal: profile.storage, splitSettings: profiles.on);
  final playlists = PlaylistsModel(profile.storage);
  final listening = ListeningModel(profile.storage);
  final bookmarks = BookmarksModel(profile.storage);
  final lyrics = LyricsModel(library, storage);
  final equalizer = EqualizerModel(profile.storage);
  final updates = UpdateModel(storage, readVersion: () async => (await PackageInfo.fromPlatform()).version);
  // 2. Load all the saved JSON files at the same time, to keep start-up quick.
  //    HomeTunes: each model reads its file defensively, but as a last resort an unexpected
  //    error in one of them is reported and that model keeps its defaults, rather than
  //    stopping the app before its first screen.
  Future<void> safely(String what, Future<void> Function() load) async {
    try {
      await load();
    } catch (e, st) {
      debugPrint('HomeTunes: loading $what failed: $e\n$st');
      storage.report('HomeTunes couldn\'t load your $what, so it started without them.');
    }
  }

  await Future.wait([
    safely('library and settings', library.load),
    safely('playlists', playlists.load),
    safely('audiobook places', listening.load),
    safely('bookmarks', bookmarks.load),
    safely('saved lyrics', lyrics.load),
    safely('equaliser settings', equalizer.load),
    safely('update settings', updates.load),
  ]);
  // Songs in playlists / Liked Songs are kept track of even when their files
  // are missing, and follow them if they move.
  // During a scan the library asks which song ids these still point at; when a file moves
  // they follow it, and when missing songs are forgotten they drop them too.
  connectSongIdFollowers(library, [playlists, listening, bookmarks, lyrics]);
  library
    ..idsUsedByOthers = profiles.idsUsedByOthers
    ..followForOthers = profiles.followMoves;
  // The green line under videos on some TVs (0.2.18): this device's choice, before any video opens.
  unawaited(setVideoEdgeTrim(library.settings.video.videoTrimEdge));

  // The Videos tab (0.1.40). Made after the library has loaded, as it follows the library's
  // video folders from their saved state.
  final videos = VideoLibraryModel(storage, library, personal: profile.storage)
    ..thumbnailer = VideoThumbnailer(p.join(storage.artDir, 'video'))
    // Genres for collections with none (4 Nov 2026; Settings › Online lookups can switch it off).
    ..genreLookup = VideoGenreLookup();
  // Ratings for films and shows with none (Part 7 step 4; Settings › Online lookups).
  videos.ratingLookup = VideoRatingLookup(omdbKey: videos.omdbKey);
  videos
    ..idsUsedByOthers = profiles.idsUsedByOthers
    ..followForOthers = profiles.followMoves;
  await safely('videos', videos.load);

  // Books whose folder moved get a new id: their listening place follows (after each rebuild,
  // only when the list of books actually changed).
  var lastBooks = library.books;
  listening.adoptMoved(lastBooks);
  library.addListener(() {
    if (identical(library.books, lastBooks)) return;
    lastBooks = library.books;
    listening.adoptMoved(lastBooks);
  });

  // The player lives for the whole app, and the system media controls
  // (Android notification/lock screen, Windows media keys) are wired to it.
  final player = PlayerModel(library, listening: listening, equalizer: equalizer);
  // Songs skipped because their file has gone (or the server is off): a notice at the bottom of
  // the window, wherever you are (12 Oct; before, only the full Now Playing screen said so).
  player.onSkipped = (note) => appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(note)));
  // Save the place in an audiobook whenever the app is put away.
  final saveOnBackground = _SaveOnBackground(player, videos);
  WidgetsBinding.instance.addObserver(saveOnBackground);
  if (Platform.isWindows) {
    // Make sure the Windows media-controls plugin is the one audio_service uses.
    AudioServiceWin.registerWith();
  }
  // Can come back null (e.g. the platform refused); the app still works, just without
  // the system controls.
  // The video playing on its page (30 Sep): the player bar and media keys follow it while it's in front.
  final watching = NowWatching(player);
  // Recently played music (0.1.45), for Home's "Jump back in".
  final history = PlayHistory(profile.storage);
  await safely('history', history.load);
  history.attach(player);
  // Your servers for music, audiobooks and videos (0.1.46); the main music server stays in LibraryModel.
  final servers = ServersModel(storage, library);
  await safely('servers', servers.load);
  // With profiles on, this person's own sign-ins and servers (phase 3).
  if (profiles.on) await safely('server sign-ins', () => servers.usePersonal(profile.storage, split: true));
  // Videos from Jellyfin servers (0.2.1): what was read last time shows at once (before the video
  // folders are scanned below); the servers are read again once the app is up. With profiles on,
  // what this person's sign-in read (phase 3).
  final serverVideos = ServerVideosModel(
    storage: profile.storage,
    shared: storage,
    servers: servers,
    videos: videos,
    appVersion: updates.currentVersion ?? '0',
  );
  await safely('server videos', serverVideos.load);
  // Music from Jellyfin servers (Part 5, 12 Dec 2026): read in the same sync as their videos;
  // what was read last time shows at once.
  final serverMusic = JellyfinMusic(
    storage: profile.storage,
    library: library,
    servers: servers,
    host: serverVideos,
    artDir: storage.artDir,
  );
  serverVideos.music = serverMusic;
  await safely('server music', serverMusic.load);
  // Manga and comics from Jellyfin's Books libraries (24 Dec 2026): read in the same sync. What's
  // finished and the favourites are this person's own.
  final comics = ComicsModel(profile.storage);
  await safely('finished manga and comics', comics.load);
  final serverComics = JellyfinComics(
    storage: profile.storage,
    comics: comics,
    servers: servers,
    host: serverVideos,
    artDir: storage.artDir,
    shared: storage,
  );
  serverVideos.comics = serverComics;
  await safely('server manga and comics', serverComics.load);
  // Which Jellyfin playlists are pulled (Part 8, 14 Dec 2026): read in the same sync; the
  // account's own and public ones only, nothing shown until ticked.
  final serverPlaylists = JellyfinPlaylists(storage: profile.storage, servers: servers, host: serverVideos);
  serverVideos.playlists = serverPlaylists;
  await safely('server playlists', serverPlaylists.load);
  // Audiobooks from Audiobookshelf servers (0.2.7): what was read last time shows at once; the
  // servers are read again once the app is up. Places go both ways (ListeningModel.onPlaceSaved).
  final serverBooks = ServerBooksModel(
      storage: profile.storage, shared: storage, servers: servers, library: library, listening: listening);
  await safely('server books', serverBooks.load);
  // The half-hourly server re-reads wait while a video is playing (0.2.12): one that finds
  // something new rebuilds the tabs, which can hold the picture for a moment on a TV.
  bool videoPlaying() => watching.video != null && watching.playing;
  // Settings › Servers › When to read the servers (0.2.18): how often, on opening, waiting while
  // a video plays (it used to always wait), and Wi-Fi only.
  final sync = library.settings.server;
  await NetworkKind.watch();
  bool holdReads() =>
      (sync.syncPauseWatching && videoPlaying()) || NetworkKind.blocks(wifiOnly: sync.syncWifiOnly);
  Duration? syncEvery() => sync.syncEveryMinutes <= 0 ? null : Duration(minutes: sync.syncEveryMinutes);
  serverVideos
    ..holdResync = holdReads
    ..syncEvery = syncEvery
    ..readOnOpen = () => sync.syncOnOpen;
  serverBooks
    ..holdResync = holdReads
    ..syncEvery = syncEvery
    ..readOnOpen = () => sync.syncOnOpen;
  // The notices follow Settings › Notifications (0.2.18).
  prefs.NotificationSettings.active = library.settings.notices;
  // Downloads from the servers (0.2.3): what was downloaded plays from here, even with the
  // server off. The engine (background_downloader) starts once the app is up.
  final downloads = DownloadsModel(
    storage: storage,
    library: library,
    playlists: playlists,
    videos: videos,
    engine: BackgroundDownloaderEngine(),
    sources: AppDownloadSources(library, videos, serverVideos, comics: serverComics),
    listening: listening,
    comics: comics,
  );
  await safely('downloads', downloads.load);
  // What's downloaded on this device is everyone's (8 Nov): the server videos, books and comics it holds
  // are remembered in the data folder, so every profile has them, signed in to that server or not.
  serverVideos.isDownloaded = downloads.isDownloaded;
  serverBooks.isDownloaded = downloads.isDownloaded;
  serverComics
    ..isDownloaded = downloads.isDownloaded
    ..downloadedFile = downloads.fileFor;
  downloads.addListener(() {
    serverVideos.downloadsChanged();
    serverBooks.downloadsChanged();
    serverComics.downloadsChanged();
  });
  serverVideos.downloadsChanged();
  serverBooks.downloadsChanged();
  serverComics.downloadsChanged();
  saveOnBackground.downloads = downloads;
  saveOnBackground.serverBooks = serverBooks;
  saveOnBackground.serverComics = serverComics;
  // Temporary copies (0.2.4): a server song or book file that starts playing is saved as it
  // plays (when that's on); one played through to its end counts as finished.
  player.onPlayedThrough = downloads.playedThrough;
  String? playingId;
  player.addListener(() {
    final t = player.current;
    if (t?.id == playingId) return;
    playingId = t?.id;
    if (t != null) downloads.startedPlaying(t);
  });
  // Films that share a name split apart, each with its own key (10 Dec 2026): sidebar links and
  // things kept offline follow.
  videos.onCollectionKeysMoved = (from, to) {
    downloads.moveKeptCollection(from, to);
    library.settings.layout.moveCollectionLinks(from, to);
  };
  // A temporary copy that's playing isn't cleared to make room (0.2.5).
  downloads.inUse = (id) => player.current?.id == id || watching.video?.id == id;
  // (Settings › Notifications › Download messages, 0.2.18: the key says which kind they are.)
  downloads.onNotice = (note) => appMessengerKey.currentState
      ?.showSnackBar(SnackBar(key: NoticeMessengerState.downloadsKey, content: Text(note)));
  // Switching profile (phase 1): every personal model reads the new person's files.
  profiles.host = _AppProfileHost(
    player: player,
    library: library,
    videos: videos,
    playlists: playlists,
    listening: listening,
    bookmarks: bookmarks,
    equalizer: equalizer,
    history: history,
    servers: servers,
    serverVideos: serverVideos,
    serverBooks: serverBooks,
  );
  final session = await MediaSession.start(player, library, watching: watching);
  debugPrint(session == null
      ? 'HomeTunes: system media controls are off'
      : 'HomeTunes: system media controls connected');

  // 3. Show the app. Everything below runs after the first screen is up.
  runApp(HomeTunesApp(
    library: library,
    playlists: playlists,
    listening: listening,
    bookmarks: bookmarks,
    lyrics: lyrics,
    equalizer: equalizer,
    player: player,
    updates: updates,
    videos: videos,
    watching: watching,
    history: history,
    servers: servers,
    serverVideos: serverVideos,
    serverBooks: serverBooks,
    downloads: downloads,
    profiles: profiles,
  ));

  // The opening picture isn't needed again: its memory goes (it's ~8 MB decoded; TVs are short).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final shown = StartScreen.shown;
    StartScreen.shown = null;
    if (shown != null) unawaited(shown.evict());
  });

  // Once the first screen has settled: is the internet reachable? If not, say which features
  // need it, with Carry on (0.1.50, offline_warning.dart). If online, look for a newer
  // HomeTunes in the background, every time it opens (0.1.51; it was once a day) unless
  // switched off; if there is one, a notice with an Update… button appears (0.1.23). And on
  // the first start after an update, show what changed since the version that ran before
  // (0.1.28, whats_new_ui.dart).
  Future<void>.delayed(const Duration(milliseconds: 1200), () async {
    await checkInternetAtStart(appNavigatorKey, messenger: appMessengerKey);
    if (InternetCheck.last ?? false) {
      unawaited(updates.checkAtStart().then((found) {
        if (found != null) showUpdateNotice(found);
      }));
    }
    if (updates.justUpdated) await showWhatsNewAfterUpdate(updates);
  });

  // Android: can we read the music files? (Shows a banner with a fix if not.)
  await library.refreshMusicAccess(rescanIfNewlyAllowed: false);

  // Pick up new / changed files in the background after start-up.
  if (library.folders.isNotEmpty) library.scanLocal(); // not awaited on purpose
  if (library.videoFolders.isNotEmpty) videos.scan(); // runs alongside; thumbnails follow
  // Read the Jellyfin servers' videos again (0.2.1), and every half hour after.
  serverVideos.start();
  // And the Audiobookshelf servers' audiobooks (0.2.7).
  serverBooks.start();
  // Downloads carry on where they were (0.2.3).
  unawaited(downloads.start().catchError((Object e) {
    debugPrint('HomeTunes: downloads could not start: $e');
    PlaybackLog.add('Downloads could not start: $e');
  }));
}

/// Switches the personal models to another profile's files (Profiles, phase 1).
class _AppProfileHost implements ProfileHost {
  _AppProfileHost({
    required this.player,
    required this.library,
    required this.videos,
    required this.playlists,
    required this.listening,
    required this.bookmarks,
    required this.equalizer,
    required this.history,
    required this.servers,
    required this.serverVideos,
    required this.serverBooks,
  });
  final ServersModel servers;
  final ServerVideosModel serverVideos;
  final ServerBooksModel serverBooks;
  final PlayerModel player;
  final LibraryModel library;
  final VideoLibraryModel videos;
  final PlaylistsModel playlists;
  final ListeningModel listening;
  final BookmarksModel bookmarks;
  final EqualizerModel equalizer;
  final PlayHistory history;

  @override
  Future<void> saveEverything() async {
    player.saveBookPlace();
    await Future.wait([
      library.flushPendingSaves(),
      videos.flushPendingSaves(),
      equalizer.flush(),
      playlists.flush(),
    ]);
  }

  @override
  Map<String, dynamic> personalSettings() => library.settings.toJsonFor(prefs.SettingScope.profile);

  @override
  Future<void> use(Storage personal, {required bool split}) async {
    PlaybackLog.add(split ? 'Switching profile' : 'Profiles switched off');
    // What's playing was the last person's: it stops and the queue empties (the plan, step 5).
    await player.stopAndEmpty();
    TypedWords.forget();
    await library.usePersonal(personal, split: split);
    await Future.wait([
      playlists.useStorage(personal),
      listening.useStorage(personal),
      bookmarks.useStorage(personal),
      equalizer.useStorage(personal),
      history.useStorage(personal),
      videos.usePersonal(personal),
    ]);
    // Phase 3: this person's own server sign-ins and what they read. The readers take the new
    // sign-ins as known before anyone is told, so a switch isn't taken for an edit (which would
    // sign the last person out); then they read this person's catalogue and the servers again.
    await servers.usePersonal(personal, split: split);
    serverVideos.knowServers();
    serverBooks.knowServers();
    await serverVideos.useStorage(personal);
    await serverVideos.music?.useStorage(personal);
    await serverVideos.comics?.comics.useStorage(personal);
    await serverVideos.comics?.useStorage(personal);
    await serverVideos.playlists?.useStorage(personal);
    await serverBooks.useStorage(personal);
    servers.announce();
    listening.adoptMoved(library.books);
  }

  @override
  Future<void> saveSettings() => library.saveSettingsNow();

  @override
  Map<String, dynamic> currentSignIns() => servers.currentSignIns();
}

/// Watches the app going into / coming out of the background (a Flutter lifecycle observer).
class _SaveOnBackground with WidgetsBindingObserver {
  final PlayerModel player;
  final VideoLibraryModel videos;
  _SaveOnBackground(this.player, this.videos);

  /// Set once downloads are loaded: told when the app goes into / comes out of the background
  /// (Keep offline and episodes ahead pause there when that's switched off; 0.2.3).
  DownloadsModel? downloads;

  /// Audiobookshelf servers (0.2.7): the latest place in a book is sent before the app sleeps.
  ServerBooksModel? serverBooks;

  /// The page and finished marks in Digital Books (0.2.37), the same way.
  JellyfinComics? serverComics;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    PlaybackLog.add('App ${state.name}${player.playing ? ' (playing)' : ''}');
    if (state == AppLifecycleState.resumed) downloads?.appInBackground(false);
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) downloads?.appInBackground(true);
    if (state == AppLifecycleState.resumed) {
      // Back from the phone's Settings: music access may have been turned on.
      player.library.refreshMusicAccess();
      // Playback may have been stopped while the app was asleep.
      player.checkAfterResume();
    } else {
      // Any other state (inactive, paused, hidden, detached) may be the last chance
      // before the app is closed, so save the book place (and anything else waiting) now.
      player.saveBookPlace();
      serverBooks?.flush();
      // (After the reader, which hears of this too, has saved its place.)
      scheduleMicrotask(() => unawaited(serverComics?.sendMarks()));
      player.library.flushPendingSaves();
      videos.flushPendingSaves();
    }
  }
}

/// The root widget. Makes every model available to the screens below it and
/// starts the [Shell] (the sidebar / bottom-bar frame that holds all the pages).
class HomeTunesApp extends StatelessWidget {
  final LibraryModel library;
  final PlaylistsModel playlists;
  final ListeningModel listening;
  final BookmarksModel bookmarks;
  final LyricsModel lyrics;
  final EqualizerModel equalizer;
  final PlayerModel player;
  final UpdateModel updates;
  final VideoLibraryModel videos;
  final NowWatching watching;
  final PlayHistory? history;
  final ServersModel? servers;
  final ServerVideosModel? serverVideos;
  final ServerBooksModel? serverBooks;
  final DownloadsModel? downloads;

  /// Profiles (phase 1). Null in tests that don't need them.
  final ProfilesModel? profiles;
  const HomeTunesApp({
    super.key,
    required this.library,
    required this.playlists,
    required this.listening,
    required this.bookmarks,
    required this.lyrics,
    required this.equalizer,
    required this.player,
    required this.updates,
    required this.videos,
    required this.watching,
    this.history,
    this.servers,
    this.serverVideos,
    this.serverBooks,
    this.downloads,
    this.profiles,
  });

  @override
  Widget build(BuildContext context) {
    // Provided as ProfilesModel? (like downloads), so screens work without it in tests
    // (profilesOf in ui/profiles/profile_ui.dart).
    // Someone else picked (phase 1): every screen starts afresh for them (each tab back to its
    // first page; the screens' own state goes), under a key of whose profile it is.
    return ChangeNotifierProvider<ProfilesModel?>.value(
      value: profiles,
      child: Selector<ProfilesModel?, String>(
        selector: (_, m) => m?.currentId ?? '',
        builder: (context, id, _) => KeyedSubtree(key: ValueKey('profile:$id'), child: _app(context)),
      ),
    );
  }

  Widget _app(BuildContext context) {
    return MultiProvider(
      providers: [
        // Models made in main() are passed in with `.value`, so Provider won't dispose them.
        // LibraryModel and each part of Settings on its own: a screen watches just the part it
        // uses (refactor phases 3 and 9).
        ...libraryProviders(library),
        ChangeNotifierProvider.value(value: playlists),
        ChangeNotifierProvider.value(value: listening),
        ChangeNotifierProvider.value(value: bookmarks),
        ChangeNotifierProvider.value(value: lyrics),
        ChangeNotifierProvider.value(value: equalizer),
        ChangeNotifierProvider.value(value: player),
        ChangeNotifierProvider.value(value: updates),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider.value(value: watching),
        if (history != null) ChangeNotifierProvider<PlayHistory>.value(value: history!),
        if (servers != null) ChangeNotifierProvider<ServersModel>.value(value: servers!),
        if (serverVideos != null) ChangeNotifierProvider<ServerVideosModel>.value(value: serverVideos!),
        // Music from Jellyfin servers (Part 5): Settings › Servers and the reading notice.
        if (serverVideos?.music != null) ChangeNotifierProvider<JellyfinMusic>.value(value: serverVideos!.music!),
        // The Digital Books tab, and what reads it from Jellyfin (24 Dec 2026).
        if (serverVideos?.comics != null) ...[
          ChangeNotifierProvider<ComicsModel>.value(value: serverVideos!.comics!.comics),
          ChangeNotifierProvider<JellyfinComics>.value(value: serverVideos!.comics!),
        ],
        // Which Jellyfin playlists are pulled (Part 8): Settings › Servers › Playlists….
        if (serverVideos?.playlists != null) ChangeNotifierProvider<JellyfinPlaylists>.value(value: serverVideos!.playlists!),
        if (serverBooks != null) ChangeNotifierProvider<ServerBooksModel>.value(value: serverBooks!),
        // Downloads (0.2.3). Read as DownloadsModel? (download_ui.dart's downloadsOf), so it's
        // provided under the nullable type and screens work without it in tests.
        ChangeNotifierProvider<DownloadsModel?>.value(value: downloads),
        // These only matter to the UI, so Provider creates (and owns) them itself.
        ChangeNotifierProvider(create: (_) => SleepTimer(player, library)),
        // The video sleep timer (0.1.63) works on the video in charge.
        ChangeNotifierProvider(
            create: (_) => VideoSleepTimer(WatchingSleepTarget(watching), library, changes: watching)),
        // The pop-out player (Part 9, 19 Dec 2026): a video in its own small window on the PC.
        ChangeNotifierProvider(
            lazy: false,
            create: (_) => PopoutController(videos: videos, music: player, watching: watching, equalizer: equalizer)),
        ChangeNotifierProvider(create: (_) => AppNav()),
        ChangeNotifierProvider(create: (_) => SelectionModel()),
      ],
      // The look from Settings › Appearance: colour theme (0.1.24), text size and corner
      // roundness (0.1.25). Only a change to one of those rebuilds this; then every screen is
      // redrawn so colours and corners read from AppColors / AppShape change too.
      child: Selector<prefs.AppearanceSettings, AppLook>(
        selector: (_, appearance) => lookOfSettings(appearance),
        builder: (context, look, _) {
          AppColors.current = look.palette;
          AppShape.scale = look.corners;
          // TV mode (0.2.0): a clear focus highlight, and the remote's arrow keys and OK button.
          final tv = context.select<prefs.AppearanceSettings, bool>((s) => s.tvLayout);
          final theme = buildTheme(look.palette, look.corners);
          return RedrawOnThemeChange(
            look: look,
            child: MaterialApp(
              title: 'HomeTunes',
              debugShowCheckedModeBanner: false,
              navigatorKey: appNavigatorKey,
              theme: tv ? tvTheme(theme, look.palette.accent) : theme,
              scrollBehavior: appScrollBehavior,
              // Text size: on top of the system's own setting. Notices go through NoticeMessenger
              // (15 seconds each, even while waiting; 1 Oct), whose key lets the start-up update
              // notice (and its dialog) be shown from outside the tree.
              // Shrink to fit small windows (0.1.41): on a computer, a small window draws
              // everything a little smaller (switch in Settings › Appearance).
              builder: (context, child) => NoticeMessenger(
                key: appMessengerKey,
                child: Builder(
                  builder: (context) => WindowScale(
                    enabled: context.select<prefs.AppearanceSettings, bool>((s) => s.scaleWithWindow),
                    child: Builder(
                      builder: (context) => TvFocus(
                        enabled: tv,
                        sounds: context.select<prefs.AppearanceSettings, bool>((s) => s.tvSounds),
                        // Over every page: how far any server being read has got (9 Nov 2026).
                        child: withTextSize(
                          context,
                          look.textSize,
                          Stack(fit: StackFit.expand, children: [child!, ServerProgressNotice(tv: tv)]),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // The TV frame in TV mode, else Shell (0.2.0: ui/tv/tv_shell.dart). With profiles
              // on, "Who's listening?" comes first (phase 1, ui/profiles/whos_listening.dart).
              home: const WhosListeningGate(child: AppHome()),
            ),
          );
        },
      ),
    );
  }
}

/// Lists can be dragged with a mouse as well as a finger, so rows that go off
/// the side of the window can be pulled across on a PC.
final appScrollBehavior = const MaterialScrollBehavior().copyWith(
  dragDevices: {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  },
);

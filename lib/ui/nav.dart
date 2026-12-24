// App navigation: which tab is showing, and how pages open inside it.
//
// Each of the seven tabs (Home, Search, Library, Books, Digital Books, Videos, Settings) has its own Navigator, so
// opening an album on the Library tab and then switching to Books and back keeps your place.
// Pages open inside the content area only, so the player bar / mini player never moves.
// Created once in main.dart and provided to the whole app; Shell builds the Navigators using
// [AppNav.keys], and screens call openAlbum / openBook / openSettings etc. to move around.
import 'package:flutter/material.dart';

import '../models/book.dart';
import '../models/comic.dart';
import '../models/playlist.dart';
import '../models/track.dart';
import '../models/video_item.dart';
import '../state/video_shuffle.dart';
import 'screens/album_screen.dart';
import 'screens/artist_screen.dart';
import 'screens/book_screen.dart';
import 'screens/comic_reader_screen.dart';
import 'screens/comic_series_screen.dart';
import 'screens/downloads_screen.dart';
import 'screens/playlist_screen.dart';
import 'screens/series_screen.dart';
import 'screens/video_collection_screen.dart';
import 'screens/video_group_screen.dart' show VideoGroupScreen;
import 'screens/settings/update_ui.dart' show appNavigatorKey;
import 'screens/video_player_screen.dart';
import 'tv/tv_book_pages.dart';
import 'tv/tv_collection_page.dart';
import 'tv/tv_downloads.dart' show TvDownloadsPage;
import 'tv/tv_groups.dart' show TvGroupPage;
import 'tv/tv_pages.dart';
import 'tv/tv_video_player.dart';

/// Keeps one Navigator per tab so album/artist pages open inside the content
/// area while the player bar stays put.
class AppNav extends ChangeNotifier {
  static const tabCount = 7; // Home, Search, Library, Books, Digital Books, Videos, Settings
  static const libraryTab = 2;
  static const booksTab = 3;
  static const comicsTab = 4; // Digital Books (24 Dec 2026), under Audiobooks; the TV has no place for it
  static const videosTab = 5; // 0.1.40
  static const settingsTab = 6;
  /// One key per tab, so we can reach each tab's Navigator from outside the widget tree.
  final List<GlobalKey<NavigatorState>> keys = List.generate(tabCount, (_) => GlobalKey<NavigatorState>());
  /// The tab currently showing (0 = Home).
  int tab = 0;

  /// TV mode's frame is showing (0.2.0, step 3 of the TV interface): albums, artists, playlists,
  /// books, series and video collections open on their TV pages (ui/tv/). Set by TvShell, and
  /// cleared by Shell.
  bool tv = false;

  /// The Navigator of the tab on screen (null if it hasn't been built yet).
  NavigatorState? get current => keys[tab].currentState;

  /// Switches to tab [i], or pops back to the tab's first page if it's already showing.
  void selectTab(int i) {
    if (i == tab) {
      // Tapping the active tab again goes back to its root.
      current?.popUntil((r) => r.isFirst);
    } else {
      tab = i;
      notifyListeners();
    }
  }

  /// Shows tab [i] as it is, without going back to its first page when it's already showing
  /// (1 Oct: "Go to the video" used [selectTab], which closed the video page it was going to).
  void showTab(int i) {
    if (i == tab) return;
    tab = i;
    notifyListeners();
  }

  // A "please show this view" note for a tab's first page (1 Oct: the sidebar's Favourite
  // audiobooks and Favourite videos). The page picks it up with [takeView].
  String? _viewRequest;
  String? get viewRequest => _viewRequest;

  static const favouriteBooksView = 'favourite-books', favouriteVideosView = 'favourite-videos';

  /// Goes to tab [i]'s first page and asks it to show [view].
  void openView(int i, String view) {
    tab = i;
    keys[i].currentState?.popUntil((r) => r.isFirst);
    _viewRequest = view;
    notifyListeners();
  }

  /// True (once) when [view] was asked for.
  bool takeView(String view) {
    if (_viewRequest != view) return false;
    _viewRequest = null;
    return true;
  }

  // A "please open this settings page" note left by openSettings, waiting for the Settings
  // screen to pick it up (it may not be built yet when the request is made).
  ({String page, String? setting})? _settingsRequest;

  /// Opens Settings at one of its pages (a `SettingsPage` name), optionally
  /// scrolled to one setting. The Settings screen picks the request up.
  void openSettings(String page, {String? setting}) {
    _settingsRequest = (page: page, setting: setting);
    tab = settingsTab;
    notifyListeners();
  }

  /// The pending [openSettings] request, cleared once taken.
  ({String page, String? setting})? takeSettingsRequest() {
    final r = _settingsRequest;
    _settingsRequest = null;
    return r;
  }

  /// Runs [f] once the next frame is drawn, and asks for that frame (0.2.5). Opening a page
  /// waits a frame so a tab that has just been switched to has its navigator; but when the tab
  /// was already showing nothing redraws, so on a still TV screen the page only opened at the
  /// next key press (seen on the test TV, 28 Oct: OK on a collection did nothing for 16 s).
  static void _afterFrame(VoidCallback f) {
    WidgetsBinding.instance.addPostFrameCallback((_) => f());
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Opens [page] on top of the current tab's stack.
  void push(Widget page) => current?.push(MaterialPageRoute(builder: (_) => page));

  // Shortcuts used all over the app. Screens are opened by id/key rather than by passing the
  // object itself, so they always show the latest data after a rescan or edit.
  void openAlbum(Album a) => push(tv ? TvAlbumPage(albumKey: a.key) : AlbumScreen(albumKey: a.key));
  void openArtist(String name) => push(tv ? TvArtistPage(name: name) : ArtistScreen(name: name));
  void openPlaylist(Playlist p) => push(tv ? TvPlaylistPage(playlistId: p.id) : PlaylistScreen(playlistId: p.id));
  void openLiked() => push(tv ? const TvPlaylistPage.liked() : const PlaylistScreen.liked());

  /// Whether the page on top of the current tab was opened as [name].
  bool _onTop(String name) {
    var top = false;
    // Looks at the top route only: returning true stops before anything is popped.
    current?.popUntil((r) {
      top = r.settings.name == name;
      return true;
    });
    return top;
  }

  /// Opens [page] over the tab that's showing, as [name], unless it's already on top.
  void _pushHere(String name, Widget page) {
    if (_onTop(name)) return;
    current?.push(MaterialPageRoute(settings: RouteSettings(name: name), builder: (_) => page));
  }

  /// The Downloads page (0.2.3). It opens over the tab that's showing (4 Nov 2026; it used to
  /// switch to the Library tab), so Back goes back to wherever it was opened from: Settings ›
  /// Servers, a playlist, the Videos tab… The TV has always done this (0.2.5).
  void openDownloads() =>
      _pushHere('downloads', tv ? const TvDownloadsPage() : const DownloadsScreen());

  /// The download queue (27 Oct): everything on its way, in the order it'll download. Over the
  /// tab that's showing, like Downloads.
  void openDownloadQueue() =>
      _pushHere('download-queue', tv ? const TvDownloadsPage(queueOnly: true) : const DownloadQueueScreen());

  /// Opens a book's page on the Books tab.
  void openBook(Book b) {
    if (tab != booksTab) {
      tab = booksTab;
      notifyListeners();
    }
    // The Books tab's navigator may not exist until the tab is shown.
    _afterFrame(() => push(tv ? TvBookPage(bookId: b.id) : BookScreen(bookId: b.id)));
  }

  /// Opens an audiobook series' page on the Books tab (0.1.75).
  void openSeries(String name) {
    if (tab != booksTab) {
      tab = booksTab;
      notifyListeners();
    }
    _afterFrame(() => push(tv ? TvSeriesPage(name: name) : SeriesScreen(name: name)));
  }

  /// Opens a manga or comic series' page on the Digital Books tab (24 Dec 2026).
  void openComicSeries(String key) {
    if (tab != comicsTab) {
      tab = comicsTab;
      notifyListeners();
    }
    _afterFrame(() => push(ComicSeriesScreen(seriesKey: key)));
  }

  /// Opens [book] in the reader, over the whole window (step 2 of the manga plan).
  void readComic(ComicSeries series, ComicBook book) => (appNavigatorKey.currentState ?? current)
      ?.push(MaterialPageRoute(builder: (_) => ComicReaderScreen(series: series, book: book)));

  /// Opens a video collection's page on the Videos tab (0.1.40). [videoId] (0.2.8, the TV): opened
  /// at that video, on its season.
  void openVideoCollection(String name, {String? videoId}) {
    if (tab != videosTab) {
      tab = videosTab;
      notifyListeners();
    }
    _afterFrame(() => push(tv ? TvCollectionPage(name: name, videoId: videoId) : VideoCollectionScreen(name: name)));
  }

  /// Opens one of the user's film collections (a group of films) on the Videos tab (8 Nov 2026).
  void openVideoGroup(String id) {
    if (tab != videosTab) {
      tab = videosTab;
      notifyListeners();
    }
    _afterFrame(() => push(tv ? TvGroupPage(groupId: id) : VideoGroupScreen(groupId: id)));
  }

  /// Opens a video's player page on the Videos tab (0.1.40). On the TV (step 5) the TV player
  /// opens full screen over everything instead.
  ///
  /// [shuffle] (0.2.6): playing its collection shuffled, in that order.
  void openVideo(VideoItem v, {VideoShuffle? shuffle}) {
    final root = appNavigatorKey.currentState;
    if (tv && root != null) {
      root.push(MaterialPageRoute(builder: (_) => TvVideoPlayerPage(videoId: v.id, shuffle: shuffle)));
      return;
    }
    if (tab != videosTab) {
      tab = videosTab;
      notifyListeners();
    }
    _afterFrame(() => push(VideoPlayerScreen(videoId: v.id, shuffle: shuffle)));
  }
}

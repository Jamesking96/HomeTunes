// The TV interface, step 3 (0.2.0): the pages. In TV mode an album, a playlist, a book and a video
// collection open on their TV pages, and everything on them works with the arrow keys and OK.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/book.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/listening_model.dart';
import 'package:hometunes/state/play_history.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/bookmarks_model.dart';
import 'package:hometunes/state/selection_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/tv/tv_book_pages.dart';
import 'package:hometunes/ui/tv/tv_collection_page.dart';
import 'package:hometunes/ui/tv/tv_focus.dart';
import 'package:hometunes/ui/tv/tv_menus.dart' show showVideoOptions;
import 'package:hometunes/ui/tv/tv_nav.dart';
import 'package:hometunes/ui/tv/tv_pages.dart';
import 'package:hometunes/ui/tv/tv_shell.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

/// Records what was asked to play; nothing is playing.
class _Player extends ChangeNotifier implements PlayerModel {
  final played = <String>[];

  @override
  Track? get current => null;
  @override
  Book? get book => null;
  @override
  bool get inBook => false;
  @override
  bool get playing => false;

  @override
  Future<void> playTracks(List<Track> tracks, {int start = 0, bool? shuffle, String? label}) async =>
      played.add('${tracks[start].title} from $label${shuffle == true ? ', shuffled' : ''}');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A videos model with one collection, Coastline: two episodes of season 1 and one of season 2.
class _Videos extends VideoLibraryModel {
  _Videos(super.storage, super.library) {
    final list = [
      for (final (s, e) in [(1, 1), (1, 2), (2, 1)])
        VideoItem(
          id: 'local:/v/Coastline S0${s}E0$e.mkv',
          path: '/v/Coastline S0${s}E0$e.mkv',
          title: 'Coastline S0${s}E0$e',
          collection: 'Coastline',
          season: s,
          episode: e,
          duration: const Duration(minutes: 41),
        ),
    ];
    videos = list;
    collections = [VideoCollection(name: 'Coastline', videos: list, category: 'TV')];
  }

  @override
  VideoCollection? collectionNamed(String name) => collections.where((c) => c.name == name || c.key == name).firstOrNull;
}

Track _t(String title, String album, int no, {String? path}) => Track(
      id: 'local:/m/$album/$title.mp3',
      source: TrackSource.local,
      title: title,
      artist: 'Harbour Lights',
      album: album,
      albumArtist: 'Harbour Lights',
      trackNumber: no,
      duration: Duration(minutes: 3, seconds: no),
      path: path,
    );

void main() {
  late Directory dir;
  late Storage storage;
  late LibraryModel lib;
  late PlaylistsModel playlists;
  late VideoLibraryModel videos;
  late AppNav nav;
  late _Player player;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_tv_pages');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    Directory(storage.artDir).createSync(recursive: true);
  });
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pumpApp(WidgetTester tester, {bool withVideos = false}) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final songs = [
      _t('Paper Lanterns', 'Paper Lanterns', 1),
      _t('Harbour Wall', 'Paper Lanterns', 2),
      _t('Salt Road', 'Paper Lanterns', 3),
      _t('Night Ferry', 'Night Ferry', 1),
    ];
    final bookParts = [
      for (var i = 1; i <= 3; i++)
        Track(
          id: 'local:/b/north/$i.mp3',
          source: TrackSource.local,
          title: 'Part $i',
          artist: 'Ada Brook',
          album: 'The Long Road North',
          albumArtist: 'Ada Brook',
          genre: 'Audiobook',
          trackNumber: i,
          duration: const Duration(minutes: 40),
        ),
    ];
    // Through library.json, as the app keeps it, so the library's look-ups are built.
    lib = LibraryModel(storage);
    await tester.runAsync(() async {
      await storage.write('library.json', {
        'local': [for (final t in [...songs, ...bookParts]) t.toJson()],
      });
      await lib.load();
    });
    playlists = PlaylistsModel(storage);
    playlists.addTracks(playlists.create('Road trip'), [songs[3], songs[1]]);
    videos = withVideos ? _Videos(storage, lib) : VideoLibraryModel(storage, lib);
    player = _Player();
    nav = AppNav();
    await tester.runAsync(() async {
      await lib.settings.appearance.setTvMode(TvMode.on);
    });
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: nav),
        ChangeNotifierProvider.value(value: playlists),
        ChangeNotifierProvider(create: (_) => ListeningModel(storage)),
        ChangeNotifierProvider(create: (_) => BookmarksModel(storage)),
        ChangeNotifierProvider(create: (_) => PlayHistory(storage)),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider(create: (_) => SelectionModel()),
        ChangeNotifierProvider<PlayerModel>.value(value: player),
      ],
      child: MaterialApp(
        theme: tvTheme(buildTheme(), AppColors.accent),
        builder: (context, child) => TvFocus(enabled: true, child: child!),
        home: const AppHome(),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, [int times = 1]) async {
    for (var i = 0; i < times; i++) {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }
  }

  /// The key ("tv-song:…") of the row or button with focus.
  String? focusedKey() {
    String? found;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      final k = e.widget.key;
      if (k is ValueKey<String> && k.value.startsWith('tv-')) {
        found = k.value;
        return false;
      }
      return true;
    });
    return found;
  }

  Future<void> holdOk(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
  }

  testWidgets('an album opens on its TV page: Play is first; ↓ to the songs; OK plays from that song', (tester) async {
    await pumpApp(tester);
    nav.openAlbum(lib.albums.firstWhere((a) => a.title == 'Paper Lanterns'));
    await tester.pumpAndSettle();
    expect(find.byType(TvAlbumPage), findsOneWidget);
    expect(find.text('ALBUM'), findsOneWidget);
    expect(focusedKey(), 'tv-page-play');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedKey(), startsWith('tv-song:'));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('Hold OK for options'), findsOneWidget); // only on the row with focus
    await press(tester, LogicalKeyboardKey.select);
    expect(player.played, ['Harbour Wall from Album · Paper Lanterns']);
    // Up to the header: Shuffle.
    await press(tester, LogicalKeyboardKey.arrowUp, 2);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(player.played.last, 'Paper Lanterns from Album · Paper Lanterns, shuffled');
  });

  testWidgets('a playlist: holding OK on a song offers Remove from this playlist', (tester) async {
    await pumpApp(tester);
    nav.openPlaylist(playlists.playlists.single);
    await tester.pumpAndSettle();
    expect(find.byType(TvPlaylistPage), findsOneWidget);
    expect(find.text('Night Ferry'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await holdOk(tester);
    expect(find.text('Remove from this playlist'), findsOneWidget);
    await tester.tap(find.text('Remove from this playlist'));
    await tester.pumpAndSettle();
    expect(playlists.playlists.single.trackIds, ['local:/m/Paper Lanterns/Harbour Wall.mp3']);
    expect(find.text('Night Ferry'), findsNothing);
  });

  // (Playing a book goes through PlayerModel's book code, which this stand-in player can't fake.)
  testWidgets('a book: Play, then one row per chapter for the remote to move through', (tester) async {
    await pumpApp(tester);
    nav.openBook(lib.books.single);
    await tester.pumpAndSettle();
    expect(find.byType(TvBookPage), findsOneWidget);
    expect(find.text('3 chapters'), findsOneWidget);
    expect(focusedKey(), 'tv-page-play');
    await press(tester, LogicalKeyboardKey.arrowDown, 2);
    expect(focusedKey(), 'tv-chapter:1');
    expect(find.text('Part 2'), findsOneWidget);
  });

  testWidgets('a video collection: a tab per season, its episodes as rows', (tester) async {
    await pumpApp(tester, withVideos: true);
    nav.openVideoCollection('Coastline');
    await tester.pumpAndSettle();
    expect(find.byType(TvCollectionPage), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.textContaining('S1 E1'), findsWidgets);
    expect(find.textContaining('S2 E1'), findsNothing);
    await tester.tap(find.text('Season 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('S2 E1'), findsWidgets);
    expect(find.textContaining('S1 E1'), findsNothing);
  });

  // 0.2.8, the user: "If I press back while in the seasons first before going back further."
  testWidgets('Back on a show\'s page: from an episode to the seasons, then back a page', (tester) async {
    await pumpApp(tester, withVideos: true);
    nav.openVideoCollection('Coastline');
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown, 2); // past the season tabs to the first episode
    expect(focusedKey(), startsWith('tv-episode:'));
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web'), isTrue);
    await tester.pumpAndSettle();
    expect(focusedKey(), 'tv-tab-Season 1');
    // From the seasons, Back is the usual one (the page closes).
    expect(await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web'), isFalse);
  });

  test('outside TV mode the usual pages open (AppHome sets this; Shell\'s tests leave it off)', () {
    expect(AppNav().tv, isFalse);
  });

  // Step 4: every menu in the options panel.
  group('menus in the options panel', () {
    Finder option(String label) => find.byKey(ValueKey('tv-option-$label'));

    testWidgets('a song: the everyday actions, then Lyrics, Details and Edit details (step 7)', (tester) async {
      await pumpApp(tester);
      nav.openAlbum(lib.albums.firstWhere((a) => a.title == 'Paper Lanterns'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await holdOk(tester);
      for (final l in ['Play next', 'Add to the queue', 'Add to a playlist', 'Add to Liked Songs', 'Go to the album', 'Go to the artist']) {
        expect(option(l), findsOneWidget, reason: l);
      }
      // The rest are further down the panel: the remote scrolls it.
      await press(tester, LogicalKeyboardKey.arrowDown, 11);
      for (final l in ['Lyrics', 'Details', 'Edit details', 'Move to Audiobooks']) {
        expect(option(l), findsOneWidget, reason: l);
      }
    });

    testWidgets('Add to a playlist › lists the playlists; choosing one adds the song and says so', (tester) async {
      await pumpApp(tester);
      nav.openAlbum(lib.albums.firstWhere((a) => a.title == 'Paper Lanterns'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown); // Paper Lanterns, the song
      await holdOk(tester);
      await tester.tap(option('Add to a playlist'));
      await tester.pumpAndSettle();
      expect(option('Road trip'), findsOneWidget);
      expect(option('Liked Songs'), findsOneWidget);
      await tester.tap(option('Road trip'));
      await tester.pump();
      expect(playlists.playlists.single.trackIds.last, 'local:/m/Paper Lanterns/Paper Lanterns.mp3');
      expect(find.text('Added to Road trip'), findsOneWidget);
    });

    testWidgets('deleting a playlist asks first; Keep it leaves it', (tester) async {
      await pumpApp(tester);
      nav.openPlaylist(playlists.playlists.single);
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('More options'));
      await tester.pumpAndSettle();
      expect(option('Open the playlist'), findsNothing); // it's open
      await tester.tap(option('Delete the playlist'));
      await tester.pumpAndSettle();
      expect(find.text('Delete "Road trip"?'), findsOneWidget);
      await tester.tap(option('Keep it'));
      await tester.pumpAndSettle();
      expect(playlists.playlists, hasLength(1));
      await tester.tap(find.bySemanticsLabel('More options'));
      await tester.pumpAndSettle();
      await tester.tap(option('Delete the playlist'));
      await tester.pumpAndSettle();
      await tester.tap(option('Delete it'));
      await tester.pumpAndSettle();
      expect(playlists.playlists, isEmpty);
      expect(find.byType(TvPlaylistPage), findsNothing); // and its page closed
    });

    testWidgets('an artist: Change picture › one of their album covers', (tester) async {
      await pumpApp(tester);
      nav.openArtist('Harbour Lights');
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('More options'));
      await tester.pumpAndSettle();
      await tester.tap(option('Change picture'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(option('Night Ferry'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();
      expect(lib.artistPictures['Harbour Lights'], isNotNull);
    });

    testWidgets('a video on its page: Play, Mark as watched, Details (no Go to: it\'s there)', (tester) async {
      await pumpApp(tester, withVideos: true);
      nav.openVideoCollection('Coastline');
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown); // past the season tabs to the first episode
      await holdOk(tester);
      for (final l in ['Play', 'Mark as watched', 'Details']) {
        expect(option(l), findsOneWidget, reason: l);
      }
      expect(option('Go to Coastline'), findsNothing);
    });

    // 0.2.8, the user: from All videos, Hold OK "should give a option to send me to that shows
    // listing … if it is part of a season it should also take me to that said season".
    testWidgets('a video elsewhere: Go to its show opens on its season, at it', (tester) async {
      await pumpApp(tester, withVideos: true);
      final v = videos.videos.firstWhere((x) => x.season == 2);
      showVideoOptions(tester.element(find.byType(TvShell)), v);
      await tester.pumpAndSettle();
      expect(option('Go to Coastline'), findsOneWidget);
      expect(find.text('Season 2, at S2 E1'), findsOneWidget);
      await tester.tap(option('Go to Coastline'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.byType(TvCollectionPage), findsOneWidget);
      expect(find.textContaining('S2 E1'), findsWidgets);
      expect(find.textContaining('S1 E1'), findsNothing);
      expect(focusedKey(), 'tv-episode:${v.id}');
    });
  });

  // ---- the connections made in the TV Navigation Designer (tv_nav.dart, 23 Dec 2026) ----

  group('connections', () {
    tearDown(() => TvNavMap.current = const TvNavMap({}));
    void connect(String page, Map<String, Map<String, Map<String, String>>> links) =>
        TvNavMap.current = TvNavMap.fromJson({'pages': {page: {'links': links}}});
    FocusNode focus() => FocusManager.instance.primaryFocus!;
    bool on(String key) => find.ancestor(of: find.byWidget(focus().context!.widget), matching: find.byKey(ValueKey(key))).evaluate().isNotEmpty;
    String? zone() {
      for (final MapEntry(:key, :value) in TvNavPageState.showing!.zones.entries) {
        if (value.nodes.contains(focus())) return key;
      }
      return TvNavZoneState.shared['menu']!.nodes.contains(focus()) ? 'menu' : null;
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey k) async {
      await tester.sendKeyEvent(k);
      await tester.pumpAndSettle();
    }

    Future<void> album(WidgetTester tester) async {
      await pumpApp(tester);
      nav.openAlbum(lib.albums.firstWhere((a) => a.title == 'Paper Lanterns'));
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      TvNavPageState.showing!.zones['buttons']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
    }

    testWidgets('a zone\'s connection is used at its edge; the rest works as before', (tester) async {
      await album(tester);
      connect('album', {
        'items': {'down': {'to': 'buttons', 'land': 'first'}, 'right': {'to': '@stay'}, 'left': {'to': 'buttons/shuffle'}},
      });
      await press(tester, LogicalKeyboardKey.arrowDown); // no connection: down to the songs, as ever
      expect(zone(), 'items');
      final first = focus();
      await press(tester, LogicalKeyboardKey.arrowDown); // inside the list: along it
      expect(zone(), 'items');
      expect(focus(), isNot(first));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(zone(), 'items');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(zone(), 'items'); // stays put
      await press(tester, LogicalKeyboardKey.arrowDown); // the last song: round to Play
      expect(on('tv-page-play'), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowLeft); // not the menu: Shuffle
      expect(on('tv-page-shuffle'), isTrue);
    });

    testWidgets('a button\'s own connection, and the last item used', (tester) async {
      await album(tester);
      connect('album', {
        'buttons/play': {'right': {'to': 'items', 'land': 'first'}},
        'buttons': {'down': {'to': 'items', 'land': 'last'}},
        'items': {'up': {'to': 'buttons', 'land': 'first'}, 'left': {'to': 'buttons', 'land': 'first'}},
      });
      await press(tester, LogicalKeyboardKey.arrowRight); // not on to Shuffle
      expect(zone(), 'items');
      await press(tester, LogicalKeyboardKey.arrowDown);
      final second = focus();
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(zone(), 'buttons');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focus(), second);
    });

    testWidgets('the remote never goes to a page that is covered', (tester) async {
      await album(tester);
      TvNavZoneState.shared['menu']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
      expect(zone(), 'menu');
      await press(tester, LogicalKeyboardKey.arrowLeft); // was: a tile of the tab's page, under the album's
      expect(zone(), 'menu');
      // Something over the whole app: nothing under it can be reached.
      final under = TvNavPageState.showing!.zones['buttons']!.nodes.first;
      expect(tvCanGo(under), isTrue);
      Navigator.of(tester.element(find.byType(TvShell)), rootNavigator: true).push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      expect(tvCanGo(under), isFalse);
    });

    testWidgets('Back: to a zone, or straight off the page past its own steps', (tester) async {
      Future<bool> back() => tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web');
      await pumpApp(tester, withVideos: true);
      nav.openVideoCollection('Coastline');
      await tester.pumpAndSettle();
      final page = TvNavPageState.showing!;
      expect(page.id, 'show');
      page.zones['items']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
      expect(await back(), isTrue); // as ever: up to the seasons
      await tester.pumpAndSettle();
      expect(zone(), 'seasons');
      connect('show', {'items': {'back': {'to': 'buttons'}}});
      page.zones['items']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
      expect(await back(), isTrue);
      await tester.pumpAndSettle();
      expect(zone(), 'buttons');
      connect('show', {'items': {'back': {'to': '@back'}}});
      page.zones['items']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
      // Left to the system's Back, which goes back a page.
      expect(await back(), isFalse);
    });

    testWidgets('the menu\'s connections are those of the page showing; a zone that isn\'t there is passed over', (tester) async {
      await album(tester);
      connect('album', {
        'menu': {'right': {'to': 'items', 'land': 'first'}},
        'buttons': {'down': {'to': 'no-such-zone'}, 'left': {'to': 'menu'}},
      });
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(zone(), 'items'); // as if there were no connection
      TvNavPageState.showing!.zones['buttons']!.nodes.first.requestFocus();
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(zone(), 'menu');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(zone(), 'items');
    });

    test('damaged connections are skipped, the good ones kept', () {
      final map = TvNavMap.fromJson({
        'pages': {
          'a': {'links': {'x': {'down': {'to': 'y', 'land': 7}, 'sideways': {'to': 'y'}, 'up': 'y', 'left': {'to': ''}}, 'z': 3}},
          'b': 4,
        },
      });
      expect(map.pages.keys, ['a']);
      expect(map.link(['a'], 'x', null, 'down')!.to, 'y');
      expect(map.pages['a']!['x']!.keys, ['down']);
      expect(TvNavMap.fromJson('nonsense').pages, isEmpty);
    });

    test('the app\'s own file is one it can read', () {
      final json = jsonDecode(File('assets/tv_navigation.json').readAsStringSync()) as Map;
      expect(json['format'], 'tv-nav/1');
      final kept = TvNavMap.fromJson(json).pages.values.expand((p) => p.values).expand((l) => l.values).length;
      final written = (json['pages'] as Map).values.expand((p) => ((p as Map)['links'] as Map).values).expand((l) => (l as Map).values).length;
      expect(kept, written);
    });
  });
}

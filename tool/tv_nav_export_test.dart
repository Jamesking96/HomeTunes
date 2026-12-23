// Makes the TV Navigation Designer's copy of HomeTunes (23 Dec 2026): a picture of every TV page
// with invented data, where its zones and buttons are, and where each arrow and Back goes today.
// It works all of that out from the real pages (lib/ui/tv/tv_nav.dart marks their zones), so run
// it again whenever a TV page changes. It never touches the connections made in the designer.
//   flutter test tool/tv_nav_export_test.dart --dart-define=OUT=<tv-nav-designer>\projects\hometunes
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/engine/video_engine.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/bookmarks_model.dart';
import 'package:hometunes/state/downloads_model.dart';
import 'package:hometunes/state/equalizer_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/listening_model.dart';
import 'package:hometunes/state/play_history.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/profiles_model.dart';
import 'package:hometunes/state/selection_model.dart';
import 'package:hometunes/state/sleep_timer.dart';
import 'package:hometunes/state/update_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/state/video_session.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/settings/settings_catalog.dart' show SettingsPage;
import 'package:hometunes/ui/screens/settings/settings_widgets.dart' show ChoiceTile, SettingsPageList;
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/tv/tv_browse.dart' show TvTabBar;
import 'package:hometunes/ui/tv/tv_focus.dart';
import 'package:hometunes/ui/tv/tv_keyboard.dart' show TvTextField;
import 'package:hometunes/ui/tv/tv_menus.dart' show showAlbumOptions;
import 'package:hometunes/ui/tv/tv_nav.dart';
import 'package:hometunes/ui/tv/tv_now_playing.dart';
import 'package:hometunes/ui/tv/tv_rail.dart';
import 'package:hometunes/ui/tv/tv_settings.dart' show tvHiddenPages;
import 'package:hometunes/ui/tv/tv_shell.dart';
import 'package:hometunes/ui/tv/tv_song_pages.dart';
import 'package:hometunes/ui/tv/tv_video_player.dart';
import 'package:hometunes/ui/tv/tv_widgets.dart';
import 'package:provider/provider.dart';

import '../test/fake_audio_engine.dart';
import '../test/fake_download_engine.dart';
import '../test/fake_video_engine.dart';

const _artists = ['Harbour Lights', 'The Slow Engines', 'Mara Quill', 'Ana Ruiz', 'Field Days'];
const _albums = [
  'Low Tide', 'Maple Street', 'Marigold', 'Matchlight', 'Meridian', 'Midnight Bus', 'Millpond', 'Mirror Lake',
  'Moth Wings', 'Mountain Rail', 'Night Ferry', 'North Pier', 'Notebook', 'Nova', 'Oak & Iron', 'Paper Lanterns',
  'Second Wind', 'Field Notes', 'Copper Sky', 'Amber Road', 'Bright Water', 'Cold Harbour', 'Driftwood', 'Echo Lane',
];
const _songs = ['Harbour Wall', 'Salt Road', 'Weathervane', 'Small Hours', 'Tidewater', 'Blue Door', 'Long Shore', 'Last Bus'];
const _genres = ['Folk', 'Indie', 'Jazz', 'Ambient', 'Rock'];

List<Track> _library() => [
      for (var a = 0; a < _albums.length; a++)
        for (var s = 0; s < 8; s++)
          Track(
            id: 'local:/m/${_albums[a]}/$s.mp3',
            source: TrackSource.local,
            title: s == 0 ? _albums[a] : _songs[(a + s) % _songs.length],
            artist: _artists[a % _artists.length],
            album: _albums[a],
            albumArtist: _artists[a % _artists.length],
            year: 2000 + a,
            genre: _genres[a % _genres.length],
            trackNumber: s + 1,
            duration: Duration(minutes: 3, seconds: 5 * s + a),
            path: '/m/${_artists[a % _artists.length]}/${_albums[a]}/$s.mp3',
            modifiedMs: 1000 * a,
          ),
    ];

List<Track> _books() {
  Track b(String title, String author, int part, {String? series, double? n}) => Track(
        id: 'local:/b/$title/$part.mp3',
        source: TrackSource.local,
        title: 'Chapter $part',
        artist: author,
        album: title,
        albumArtist: author,
        genre: 'Audiobook',
        series: series,
        seriesIndex: n,
        trackNumber: part,
        duration: const Duration(minutes: 52),
        path: '/b/$title/$part.mp3',
      );
  return [
    for (final (t, a, s, n) in [
      ('The Long Road North', 'Ada Brook', 'Northlands', 1.0), ('Winter at the Pass', 'Ada Brook', 'Northlands', 2.0),
      ('The Last Ferry', 'Ada Brook', 'Northlands', 3.0), ('Glasshouse', 'Tom Reyes', null, null), ('A Quiet Year', 'Lena Ford', null, null),
      ('Small Engines', 'Tom Reyes', 'The Workshop', 1.0), ('Brass and Bone', 'Tom Reyes', 'The Workshop', 2.0), ('Paper Moons', 'Lena Ford', null, null),
      ('Still Water', 'Ada Brook', null, null), ('The Clockmaker', 'Tom Reyes', null, null),
    ])
      for (var i = 1; i <= 8; i++) b(t, a, i, series: s, n: n),
  ];
}

const _lorem = 'A made-up story about a small harbour town, the people who stay there through the winter and the '
    'ones who only come for the summer. This description is long on purpose, so that it is folded on the page and the '
    'remote can move onto it to read the rest: that makes it a stop of its own between the buttons and the list below, '
    'which is just what needs a connection. It goes on for a few lines more so that it is always too long to fit in the '
    'space it has, whatever the size of the text, and says nothing else of any use to anyone who reads this far.';

class _Videos extends VideoLibraryModel {
  _Videos(super.storage, super.library) {
    VideoItem item(String c, String t, {int? s, int? e, String category = 'TV', int? year}) => VideoItem(
          id: 'local:/v/$c/$t.mkv',
          path: '/v/$c/$t.mkv',
          title: t,
          collection: c,
          category: category,
          season: s,
          episode: e,
          year: year,
          duration: const Duration(minutes: 41, seconds: 12),
        );
    const eps = ['The Harbour', 'Low Water', 'The Lighthouse', 'Night Crossing', 'Return', 'The Long Pier', 'Fog', 'Landfall'];
    collections = [
      for (final (name, category) in const [('Ashfall', 'Anime'), ('Coastline', 'TV'), ('Paper Dragons', 'Anime'), ('Quiet Streets', 'TV')])
        VideoCollection(name: name, category: category, year: 2024, description: _lorem, videos: [
          for (final s in [1, 2, 3])
            for (var e = 1; e <= 8; e++) item(name, eps[e - 1], s: s, e: e, category: category, year: 2021 + s),
        ]),
      for (final (name, year) in const [
        ('Paper Boats', 1998), ('The Long Road', 2011), ('The Long Road 2', 2014), ('The Long Road 3', 2018), ('Night Market', 2005),
        ('Silver Line', 2020), ('Tall Grass', 2016), ('Winterlight', 2022),
      ])
        VideoCollection(name: name, category: 'Films', year: year, description: _lorem, videos: [item(name, name, category: 'Films', year: year)]),
    ]..sort((a, b) => a.name.compareTo(b.name));
    videos = [for (final c in collections) ...c.videos];
  }

  @override
  VideoItem? byId(String id) => videos.where((v) => v.id == id).firstOrNull;
  @override
  VideoCollection? collectionNamed(String name) => collections.where((c) => c.name == name || c.key == name).firstOrNull;
  @override
  VideoCollection? collectionOf(VideoItem v) => collectionNamed(v.collection);
  @override
  List<VideoCollection> filmsIn(g) => [for (final c in collections) if (g.keys.contains(c.key)) c];
  @override
  String? playableFile(VideoItem v) => v.path;
}

/// What the designer calls each zone.
const _names = {
  'menu': 'Menu', 'tabs': 'Tabs', 'types': 'Types', 'filters': 'Filter buttons', 'actions': 'Sort and shuffle', 'items': 'List',
  'letters': 'A–Z strip', 'buttons': 'Buttons', 'description': 'Description', 'seasons': 'Seasons', 'albums': 'Albums row',
  'keyboard': 'Keyboard', 'results': 'Results', 'pages': 'Settings pages', 'settings': 'Settings', 'bar': 'Progress bar',
  'transport': 'Player buttons', 'extras': 'More buttons', 'options': 'Options', 'carry-on': 'Carry on', 'recently-played': 'Recently played',
  'playlists': 'Your playlists', 'new-music': 'New music', 'new-audiobooks': 'New audiobooks', 'new-videos': 'New videos',
};

/// Things whose own label is what's playing, who's using it or what was typed.
const _called = {'profile': 'Switch profile', 'now-playing': 'Now playing', 'suggestion': 'A suggested word'};

/// What sort of thing it is, for the designer to show.
String? kindOf(FocusNode n) {
  String? of(Widget w) => switch (w) {
        SwitchListTile() || CheckboxListTile() || Switch() || Checkbox() => 'toggle',
        ChoiceTile() || SegmentedButton() || ChoiceChip() || DropdownButton() => 'choice',
        Slider() => 'slider',
        TextField() || TvTextField() => 'text',
        ButtonStyleButton() || IconButton() || TvPressable() => 'button',
        _ => null,
      };
  String? kind;
  n.context!.visitAncestorElements((e) {
    if (e.widget is TvNavZone || e.widget is SettingsPageList) return false;
    final k = of(e.widget);
    if (kind == null) {
      kind = k;
    } else if (e.widget is SegmentedButton || e.widget is ChoiceChip) {
      kind = 'choice'; // its parts are buttons
    }
    return kind == null || kind == 'button';
  });
  return kind ?? 'button';
}

const _keys = {
  'up': LogicalKeyboardKey.arrowUp,
  'down': LogicalKeyboardKey.arrowDown,
  'left': LogicalKeyboardKey.arrowLeft,
  'right': LogicalKeyboardKey.arrowRight,
};

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\tv-nav');

  testWidgets('the TV pages for the TV Navigation Designer', (tester) async {
    TvNavMap.current = const TvNavMap({}); // what happens today, without any connections
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (_) async => null);
    await tester.runAsync(() async {
      Future<void> font(String family, List<String> files) async {
        for (final f in files) {
          if (!File(f).existsSync()) continue;
          await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())))).load();
        }
      }

      await font('Roboto', [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf', r'C:\Windows\Fonts\seguisb.ttf']);
      await font('MaterialIcons', ['${Platform.environment['FLUTTER_ROOT']}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf']);
    });
    Directory('$out\\images').createSync(recursive: true);
    final dir = Directory(r'C:\Temp\ht\preview-data\tv-nav')..createSync(recursive: true);
    for (final e in dir.listSync()) {
      e.deleteSync(recursive: true);
    }
    final storage = Storage.at(dir);
    Directory(storage.artDir).createSync(recursive: true);
    final lib = LibraryModel(storage);
    await tester.runAsync(() async {
      await storage.write('library.json', {'local': [for (final t in [..._library(), ..._books()]) t.toJson()]});
      await lib.load();
      await lib.settings.appearance.setTvMode(TvMode.on);
    });
    final songs = lib.songsByTitle;
    final albums = lib.albums;
    final playlists = PlaylistsModel(storage);
    for (final (i, name) in ['Sunday morning', 'Road trip', 'Late night', 'Kitchen'].indexed) {
      playlists.addTracks(playlists.create(name), songs.skip(i * 7).take(10 + i));
    }
    for (final t in songs.take(12)) {
      playlists.toggleLike(t);
    }
    final listening = ListeningModel(storage);
    final north = lib.books.firstWhere((b) => b.title == 'The Long Road North');
    await tester.runAsync(() => listening.record(north, north.parts[3].id, const Duration(minutes: 20)));
    final history = PlayHistory(storage);
    for (final (i, a) in albums.take(5).indexed) {
      history.record(PlayedItem(PlayedKind.album, a.key, a.title, 200 - i));
    }
    history.record(const PlayedItem(PlayedKind.liked, '', 'Liked Songs', 100));
    final VideoLibraryModel videos = _Videos(storage, lib);
    final trilogy = videos.groups.create('The Long Road films', [for (final c in videos.collections) if (c.name.startsWith('The Long Road')) c]);
    final nav = AppNav();
    // As on a TV with profiles on and a server to download from, so Settings has all its switches.
    final downloads = DownloadsModel(
        storage: storage, library: lib, playlists: playlists, videos: videos, engine: FakeEngine(), sources: FakeSources(), android: true);
    final profiles = ProfilesModel(storage);
    await tester.runAsync(() async {
      await downloads.load();
      await storage.write(ProfilesModel.fileName, {
        'on': true,
        'profiles': [
          {'id': 'p1', 'name': 'Sam', 'colour': '#FF7A59', 'icon': 'headphones'},
          {'id': 'p2', 'name': 'Alex', 'colour': '#4FC3F7', 'icon': 'star'},
        ],
        'last': 'p1',
        'openLast': true,
      });
      await profiles.load();
    });
    final player = PlayerModel(lib, engine: FakeAudioEngine());
    final lanterns = albums.firstWhere((a) => a.title == 'Paper Lanterns');
    await tester.runAsync(() => player.playTracks(lanterns.tracks, start: 1, label: 'Album · Paper Lanterns'));
    final engine = FakeVideoEngine();
    late final session = VideoSession(
      engine: engine,
      videos: videos,
      music: player,
      videoId: videos.collectionNamed('Coastline')!.videos[2].id,
      upNextTick: const Duration(seconds: 1),
      tracksSettle: Duration.zero,
    );

    const width = 960.0, height = 540.0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(width, height);
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    // Focus waits here while a picture is taken, so nothing on the page is lit up.
    final parking = FocusNode(debugLabel: 'parking');
    final app = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: nav),
        ChangeNotifierProvider.value(value: playlists),
        ChangeNotifierProvider.value(value: listening),
        ChangeNotifierProvider.value(value: history),
        ChangeNotifierProvider(create: (_) => BookmarksModel(storage)),
        ChangeNotifierProvider<PlayerModel>.value(value: player),
        ChangeNotifierProvider(create: (_) => SleepTimer(player, lib)),
        ChangeNotifierProvider(create: (_) => SelectionModel()),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider(create: (_) => EqualizerModel(storage)),
        ChangeNotifierProvider<DownloadsModel?>.value(value: downloads),
        ChangeNotifierProvider<ProfilesModel?>.value(value: profiles),
        ChangeNotifierProvider(create: (_) => UpdateModel(storage, readVersion: () async => '0.2.26')),
      ],
      child: RepaintBoundary(
        key: key,
        child: MaterialApp(
          navigatorKey: app,
          debugShowCheckedModeBanner: false,
          theme: tvTheme(buildTheme(), AppColors.accent),
          builder: (context, child) => TvFocus(
            enabled: true,
            child: Stack(children: [child!, Focus(focusNode: parking, skipTraversal: true, child: const SizedBox.shrink())]),
          ),
          home: const AppHome(),
        ),
      ),
    ));

    // Not pumpAndSettle: a spinner or a playing video would never settle.
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    // Quick frames: too little time passes for a tab with focus to be shown.
    Future<void> frames() async {
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
    }

    final pages = <Map<String, Object?>>[];
    final settingsPages = {for (final p in SettingsPage.values) if (!tvHiddenPages.contains(p)) p.title: 'settings-${p.name.toLowerCase()}'};

    Future<void> page(String id, String title, Future<void> Function() open,
        {double tall = height, String? group, String? parent, Map<String, String> opens = const {}, Map<String, String> names = const {}}) async {
      tester.view.physicalSize = Size(width, tall);
      await open();
      await settle();
      parking.requestFocus();
      await settle();
      // A page inside another ([TvNavPage.part]): its headings' parts are its zones.
      bool here() => TvNavPageState.showing?.ids.contains(id) ?? false;
      expect(here(), isTrue, reason: '$id: ${TvNavPageState.showing?.ids}');
      final titles = <String, String>{};
      final screen = Offset.zero & Size(width, tall);
      Map<String, TvNavZoneState> zonesNow() => {
            if (id != 'options' && id != 'now-playing' && id != 'video-player') ...TvNavZoneState.shared,
            ...?TvNavPageState.showing?.zones,
          };
      Map<String, List<FocusNode>> nodesNow() => <String, List<FocusNode>>{
            for (final (key, all) in [
              for (final MapEntry(:key, :value) in zonesNow().entries)
                if (parent != null && value.widget.headings)
                  for (final p in value.parts) (() {
                    titles[p.id] = p.id == 'top' ? 'Top of the page' : p.title;
                    return (p.id, p.nodes);
                  })()
                else
                  (key, value.nodes),
            ])
              key: [for (final n in all) if (screen.contains(n.rect.center)) n]
                ..sort((a, b) => (a.rect.top - b.rect.top).abs() > 6 ? a.rect.top.compareTo(b.rect.top) : a.rect.left.compareTo(b.rect.left)),
          }..removeWhere((_, v) => v.isEmpty);
      var nodes = nodesNow();
      final order = nodes.keys.toList()
        ..sort((a, b) {
          final x = nodes[a]!.first.rect, y = nodes[b]!.first.rect;
          return (a == 'menu' ? -1 : 0).compareTo(b == 'menu' ? -1 : 0) != 0 ? (a == 'menu' ? -1 : 1) : (x.top != y.top ? x.top.compareTo(y.top) : x.left.compareTo(y.left));
        });
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await b.toImage(pixelRatio: 1.5)).toByteData(format: ui.ImageByteFormat.png);
        File('$out\\images\\$id.png').writeAsBytesSync(png!.buffer.asUint8List());
      });

      String? zoneNow() {
        final f = FocusManager.instance.primaryFocus;
        for (final MapEntry(:key, :value) in nodesNow().entries) {
          if (value.contains(f)) return key;
        }
        return null;
      }

      List<int> box(Rect r) => [r.left.round(), r.top.round(), r.width.round(), r.height.round()];
      final fresh0 = {for (final z in order) z: [for (final n in nodes[z]!) n.rect.intersect(screen)]};
      String labelFor(FocusNode n) {
        final id = TvNavItem.of(n), label = _called[id] ?? TvNavItem.labelOf(n);
        final name = label.isNotEmpty ? label : id == null ? '' : '${kindOf(n)![0].toUpperCase()}${kindOf(n)!.substring(1)}';
        final number = RegExp(r'\..*-(\d+)$').firstMatch(id ?? '')?.group(1);
        return number == null || label.endsWith(number) ? name : '$name $number';
      }

      // Where everything is, before any key is pressed (a press can scroll the page or change it).
      final looks = {
        for (final z in order)
          z: (
            box(nodes[z]!.map((n) => n.rect).reduce((a, b) => a.expandToInclude(b)).intersect(screen)),
            [for (final n in nodes[z]!) {
              'id': ?TvNavItem.of(n), 'label': labelFor(n), 'rect': box(n.rect.intersect(screen)),
              if (TvNavItem.of(n) != null) 'kind': ?kindOf(n),
              if (z == 'pages') 'opens': ?settingsPages[TvNavItem.labelOf(n)],
            }],
          ),
      };
      final scrolls = {
        for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable)))
          if (s.position.hasPixels) s: s.position.pixels,
      };
      // The page as it was at first, opened again if a press changed it.
      Future<List<FocusNode>> fresh(String z) async {
        void scrollBack() {
          for (final s in tester.stateList<ScrollableState>(find.byType(Scrollable))) {
            if (!s.position.hasPixels) continue;
            final to = scrolls[s] ?? (s.position.axis == Axis.vertical ? 0.0 : s.position.pixels);
            if (s.position.pixels != to) s.position.jumpTo(to);
          }
        }

        parking.requestFocus();
        await frames();
        if (here()) scrollBack();
        await settle();
        bool same(Map<String, List<FocusNode>> now) => order.every((z) => now[z]?.length == looks[z]!.$2.length);
        if (here() && same(nodes = nodesNow())) return nodes[z]!;
        await open();
        await settle();
        parking.requestFocus();
        await settle();
        scrollBack();
        await settle();
        nodes = nodesNow();
        expect(here(), isTrue);
        expect(nodes[z], isNotNull, reason: '$id: $z'); // (Settings may show another of its pages now)
        return nodes[z]!;
      }

      final zones = <Map<String, Object?>>[];
      // The menu last: it takes focus on the page's own place, which is where the others land.
      int? place;
      for (final z in [...order.where((z) => z != 'menu'), ...order.where((z) => z == 'menu')]) {
        var list = await fresh(z);
        // The tabs and the menu always take focus on the one showing.
        final showing = list.first.context!.findAncestorWidgetOfExactType<TvTabBar>() != null || list.first.context!.findAncestorWidgetOfExactType<TvRail>() != null || z == 'pages';
        var selected = 0;
        if (z == 'menu') {
          selected = place ?? 0;
        } else if (z == 'pages') {
          final now = parent == null ? 'settings-library' : id;
          selected = list.indexWhere((n) => settingsPages[TvNavItem.labelOf(n)] == now);
          expect(selected, isNonNegative);
        } else if (showing) {
          list.last.requestFocus();
          await frames();
          selected = list.indexWhere((n) => n.hasPrimaryFocus).clamp(0, list.length - 1);
          parking.requestFocus();
          await frames();
        }
        final today = <String, Object?>{};
        for (final MapEntry(key: name, value: k) in _keys.entries) {
          // From the zone's first item, along to its edge and out.
          list = await fresh(z);
          list[showing ? selected.clamp(0, list.length - 1) : 0].requestFocus();
          await frames();
          if (!showing) {
            list.first.requestFocus();
            await frames();
          }
          // Flutter retraces its last step on the opposite arrow: forget the arrow tried before.
          final at = FocusManager.instance.primaryFocus!;
          FocusTraversalGroup.maybeOf(at.context!)?.invalidateScopeData(at.nearestScope!);
          String? to;
          for (var i = 0; i < 60; i++) {
            final before = FocusManager.instance.primaryFocus;
            await tester.sendKeyEvent(k);
            await frames();
            final now = zoneNow();
            if (now != z) {
              to = now;
              if (now == null) debugPrint('$id: $z $name goes outside the zones, to ${FocusManager.instance.primaryFocus} ${FocusManager.instance.primaryFocus?.rect} ${TvNavItem.labelOf(FocusManager.instance.primaryFocus!)}');
              break;
            }
            if (FocusManager.instance.primaryFocus == before && z != 'letters') break;
          }
          final landed = to == null ? -1 : nodes[to]?.indexWhere((n) => n.hasPrimaryFocus) ?? -1;
          if (to == 'menu' && landed >= 0) place = math.min(place ?? landed, landed); // (what's playing, at its end, can be nearer)
          today[name] = {'to': to ?? '@stay', if (to != null) 'land': landed == 0 ? 'first' : 'nearest'};
          parking.requestFocus();
          await frames();
          if (id == 'video-player') await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // keeps its controls up
          await frames();
        }
        if (z == 'menu') {
          // Where → goes depends on the place highlighted: come in the way the remote does, with ←.
          final before = [for (final o in zones) if ((o['today']! as Map)['left']['to'] == 'menu') o['id']! as String].firstOrNull;
          if (before != null) {
            await fresh(before);
            nodes[before]!.first.requestFocus();
            await settle();
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
            await settle();
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await settle();
            today['right'] = {'to': zoneNow() ?? before, 'land': 'nearest'};
          }
        }
        list = await fresh(z);
        list.first.requestFocus();
        await frames();
        final handled = await tester.sendKeyEvent(LogicalKeyboardKey.goBack, physicalKey: PhysicalKeyboardKey.browserBack, platform: 'web');
        await frames();
        final after = zoneNow();
        today['back'] = !handled
            ? {'to': '@back'}
            : after == null || after == z
                ? {'to': '@app', if (id == 'video-player') 'note': 'Hides the controls; again closes the video'}
                : {'to': after, 'land': 'first'};
        if (id == 'video-player') {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await settle();
        }
        zones.insert(z == 'menu' ? 0 : zones.length, {
          'id': z,
          'label': names[z] ?? titles[z] ?? _names[z] ?? z,
          if (titles.containsKey(z)) 'parent': 'settings',
          if (z == 'menu') 'shared': true,
          if (showing) 'showing': selected,
          if (z == 'pages') 'follows': true,
          'rect': looks[z]!.$1,
          'opens': ?opens[z],
          'items': looks[z]!.$2,
          'today': today,
        });
      }
      if (titles.isNotEmpty) {
        for (final t in titles.keys) {
          expect(const ['menu', 'pages', 'settings'], isNot(contains(t)), reason: '$id: a heading has the name of a zone');
        }
        final all = [for (final t in titles.keys) for (final n in fresh0[t]!) n];
        zones.add({'id': 'settings', 'label': 'All of $title', 'rect': box(all.reduce((a, b) => a.expandToInclude(b))), 'items': <Object>[]});
      }
      pages.add({'id': id, 'title': title, 'group': ?group, 'parent': ?parent, 'height': tall.round(), 'image': 'images/$id.png', 'zones': zones});
      parking.requestFocus();
      await settle();
    }

    Future<void> tab(int t) async {
      nav.current?.popUntil((r) => r.isFirst);
      nav.selectTab(t);
      await settle();
      nav.current?.popUntil((r) => r.isFirst);
      await settle();
    }

    Future<void> Function() inside(int t, void Function() open) => () async {
          await tab(t);
          open();
        };

    const main = 'Main pages', music = 'Music', books = 'Audiobooks', video = 'Videos', over = 'Over everything';
    await page('home', 'Home', () => tab(0), tall: 1400, group: main, opens: {
      'carry-on': 'now-playing', 'recently-played': 'album', 'playlists': 'playlist', 'new-music': 'album', 'new-audiobooks': 'book', 'new-videos': 'show',
    });
    await page('music', 'Music', () => tab(AppNav.libraryTab), group: main, opens: {'items': 'album'}, names: {'items': 'Albums'});
    await page('audiobooks', 'Audiobooks', () => tab(AppNav.booksTab), group: main, opens: {'items': 'series'}, names: {'items': 'Books'});
    await page('videos', 'Videos', () => tab(AppNav.videosTab), group: main, opens: {'items': 'show'}, names: {'items': 'Posters'});
    await page('search', 'Search', () async {
      await tab(1);
      Focus.of(tester.element(find.descendant(of: find.byKey(const ValueKey('tv-key-a')), matching: find.byType(TvFocusFrame)))).requestFocus();
      await settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    }, group: main);
    Future<void> Function() settings(String name) => () async {
          await tab(AppNav.settingsTab);
          // The page with focus is the one shown.
          TvNavPageState.showing!.zones['pages']!.nodes.firstWhere((n) => n.debugLabel == 'tv settings $name').requestFocus();
          await settle();
        };
    await page('settings', 'Settings', settings('library'), tall: 700, group: main, names: {'settings': 'The page showing'});
    for (final p in SettingsPage.values) {
      if (tvHiddenPages.contains(p)) continue;
      // As tall as what's on it.
      tester.view.physicalSize = const Size(width, 5000);
      await settings(p.name)();
      final nodes = TvNavPageState.showing!.zones['settings']?.nodes ?? const [];
      final bottom = nodes.fold(0.0, (m, n) => math.max(m, n.rect.bottom));
      await page('settings-${p.name.toLowerCase()}', p.title, settings(p.name),
          group: main, parent: 'settings', tall: math.max(700.0, bottom + 90).roundToDouble());
    }

    await page('album', 'Album', inside(AppNav.libraryTab, () => nav.openAlbum(lanterns)), group: music, opens: {'items': 'now-playing'}, names: {'items': 'Songs'});
    await page('artist', 'Artist', inside(AppNav.libraryTab, () => nav.openArtist('Harbour Lights')),
        group: music, tall: 760, opens: {'items': 'now-playing', 'albums': 'album'}, names: {'items': 'Songs'});
    await page('playlist', 'Playlist', inside(AppNav.libraryTab, () => nav.openPlaylist(playlists.playlists[1])),
        group: music, opens: {'items': 'now-playing'}, names: {'items': 'Songs'});
    await page('song-list', 'Genre or folder', inside(AppNav.libraryTab, () => nav.push(const TvGenrePage(genre: 'Folk'))),
        group: music, opens: {'items': 'now-playing'}, names: {'items': 'Songs'});
    await page('book', 'Audiobook', inside(AppNav.booksTab, () => nav.openBook(north)), group: books, opens: {'items': 'now-playing'}, names: {'items': 'Chapters'});
    await page('series', 'Book series', inside(AppNav.booksTab, () => nav.openSeries('Northlands')), group: books, opens: {'items': 'book'}, names: {'items': 'Books'});
    await page('show', 'TV show', inside(AppNav.videosTab, () => nav.openVideoCollection('Coastline')),
        group: video, opens: {'items': 'video-player'}, names: {'items': 'Episodes'}, tall: 760);
    await page('film', 'Film', inside(AppNav.videosTab, () => nav.openVideoCollection('Paper Boats')), group: video);
    await page('film-collection', 'Film collection', inside(AppNav.videosTab, () => nav.openVideoGroup(trilogy.id)),
        group: video, opens: {'items': 'film'}, names: {'items': 'Films'}, tall: 640);
    await page('options', 'Options panel', inside(AppNav.libraryTab, () => showAlbumOptions(tester.element(find.byType(TvShell)), lanterns)), group: over);
    app.currentState!.pop();
    await settle();
    await page('now-playing', 'Now playing', () async {
      await tab(0);
      openTvNowPlaying(tester.element(find.byType(TvShell)));
    }, group: over);
    app.currentState!.popUntil((r) => r.isFirst);
    await settle();
    await page('video-player', 'Video player', () async {
      app.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => TvVideoView(
          session: session,
          picture: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFF6B7FA8), Color(0xFFC9A27E), Color(0xFF23415A)],
                stops: [0, 0.55, 0.56],
              ),
            ),
          ),
        ),
      ));
      await settle();
      engine.loaded(
        length: const Duration(minutes: 41, seconds: 12),
        audio: const [MediaTrack('1', language: 'eng', channels: '5.1', codec: 'ac3')],
        subtitles: const [MediaTrack('3', language: 'eng', title: 'Full')],
      );
      engine.moveTo(const Duration(minutes: 18, seconds: 40));
      session.shown();
    }, group: over);

    // The menu's places open their pages.
    const places = {'Home': 'home', 'Music': 'music', 'Audiobooks': 'audiobooks', 'Videos': 'videos', 'Search': 'search', 'Settings': 'settings'};
    for (final pg in pages) {
      for (final z in pg['zones']! as List<Map<String, Object?>>) {
        if (z['id'] != 'menu') continue;
        final items = z['items']! as List<Map<String, Object?>>;
        for (final it in items) {
          final to = places[it['label']] ?? (it['id'] == 'now-playing' ? 'now-playing' : null);
          if (to != null) it['opens'] = to;
        }
      }
    }
    File('$out\\app.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert({
      'format': 'tv-nav-app/1',
      'id': 'hometunes',
      'name': 'HomeTunes',
      'generated': 'tool/tv_nav_export_test.dart',
      'screen': [width.round(), height.round()],
      'pages': pages,
    }));

    await tester.pumpWidget(const SizedBox());
    session.dispose();
    player.dispose();
    await tester.pump(const Duration(seconds: 20));
  }, timeout: const Timeout(Duration(minutes: 15)));
}

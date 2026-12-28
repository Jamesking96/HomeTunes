// Draws the Digital Books tab off-screen (nothing is shown on the PC) into C:\Temp\ht\preview: the tab and a
// series' page on the PC and on a phone, the empty tab, and the phone's Home with the Settings cog.
// Invented titles and plain coloured covers.
//   flutter test tool/comics_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/download.dart';
import 'package:hometunes/models/quick_link.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/bookmarks_model.dart';
import 'package:hometunes/state/comic_names.dart';
import 'package:hometunes/state/comics_model.dart';
import 'package:hometunes/state/downloads_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/listening_model.dart';
import 'package:hometunes/state/lyrics_model.dart';
import 'package:hometunes/state/now_watching.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/selection_model.dart';
import 'package:hometunes/state/sleep_timer.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/shell.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:provider/provider.dart';

import '../test/fake_audio_engine.dart';
import '../test/fake_download_engine.dart';

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');

  testWidgets('Digital Books tab previews', (tester) async {
    final dir = Directory(r'C:\Temp\ht\preview-data\hometunes_comics_preview');
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        await (FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())))).load();
      }
      final icons = File('${Platform.environment['FLUTTER_ROOT']}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf');
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      Directory(out).createSync(recursive: true);
      for (var i = 0; i < 8; i++) {
        final r = ui.PictureRecorder();
        final c = Canvas(r), hue = HSVColor.fromAHSV(1, i * 45.0, 0.5, 0.7).toColor();
        c.drawRect(const Rect.fromLTWH(0, 0, 200, 300), Paint()..color = hue);
        c.drawCircle(Offset(60.0 + i * 12, 130), 60, Paint()..color = Colors.white24);
        final img = await r.endRecording().toImage(200, 300);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('${dir.path}\\$i.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
    final storage = Storage.at(dir);
    var n = 0;
    final books = [
      for (final (name, files) in [
        ('Night Harbour', [for (var i = 1; i <= 13; i++) 'Night Harbour v${'$i'.padLeft(2, '0')} (2021).cbz']),
        ('The Glass Orchard', [
          for (var i = 1; i <= 9; i++) 'Glass Orchard 00$i - The Long Winter 0$i.cbz',
          'Glass Orchard Special 01 - A Quiet Song.cbz',
          'The Orchard Companion.cbz',
        ]),
        ('Paper Moon', [for (var i = 1; i <= 27; i++) 'Paper_Moon_Chp-${'$i'.padLeft(3, '0')}.cbr']),
        ('Copper Sky', ['Copper Sky 1.cbz', 'Copper Sky 2.cbz']),
        ('Salt and Smoke', ['Salt and Smoke 1.cbz']),
      ])
        for (final f in files)
          comicBook(id: 'jfc:s:${n++}', file: f, folder: name, folderKey: 's|$name', cover: n % 9 == 0 ? null : '${dir.path}\\${n % 8}.png'),
    ];
    final comics = ComicsModel(storage)..setServerComics('s', books);
    await tester.runAsync(() async {
      await comics.setFinished(comics.byKey('s|Night Harbour')!.books.take(4), true);
      await comics.setFinished(comics.byKey('s|Salt and Smoke')!.books, true);
      await comics.setFavourite(comics.byKey('s|The Glass Orchard')!, true);
      await comics.savePlace(comics.byKey('s|The Glass Orchard')!.books[2], page: 11, pages: 24);
    });
    final lib = LibraryModel(storage)
      ..tracks = [
        Track(id: 'local:a', source: TrackSource.local, title: 'A', artist: 'The Lanterns', album: 'First Light', albumArtist: 'The Lanterns'),
      ];
    await tester.runAsync(() => lib.addQuickLink(const QuickLink(QuickLinkKind.comic, 's|The Glass Orchard', 'The Glass Orchard')));
    // Some of it downloaded, some on its way.
    late DownloadsModel dl;
    await tester.runAsync(() async {
      final engine = FakeEngine();
      dl = DownloadsModel(
        storage: storage,
        library: lib,
        playlists: PlaylistsModel(storage),
        videos: VideoLibraryModel(storage, lib),
        engine: engine,
        sources: FakeSources(),
        comics: comics,
      );
      await dl.start();
      final orchard = comics.byKey('s|The Glass Orchard')!, sky = comics.byKey('s|Copper Sky')!;
      dl.download([for (final b in orchard.books.take(5)) DownloadItem.comic(b, orchard)], const DownloadQuality.original());
      await dl.setKept(KeepKind.comic, sky.key, sky.name, true);
      await pumpEvents();
      for (final b in [...orchard.books.take(3), ...sky.books]) {
        await engine.finish(b.id, bytes: 31000000);
      }
      await engine.progress(orchard.books[3].id, 0.6, expected: 42000000);
    });
    final player = PlayerModel(lib, engine: FakeAudioEngine());
    final key = GlobalKey();

    Future<AppNav> show(Size size, ComicsModel m) async {
      final nav = AppNav();
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(MultiProvider(
        key: UniqueKey(),
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider<ComicsModel>.value(value: m),
          ChangeNotifierProvider<DownloadsModel?>.value(value: dl),
          ChangeNotifierProvider(create: (_) => PlaylistsModel(storage)),
          ChangeNotifierProvider(create: (_) => ListeningModel(storage)),
          ChangeNotifierProvider(create: (_) => BookmarksModel(storage)),
          ChangeNotifierProvider(create: (_) => VideoLibraryModel(storage, lib)),
          ChangeNotifierProvider(create: (_) => NowWatching(player)),
          ChangeNotifierProvider<PlayerModel>.value(value: player),
          ChangeNotifierProvider(create: (_) => SelectionModel()),
          ChangeNotifierProvider(create: (_) => SleepTimer(player, lib)),
          ChangeNotifierProvider(create: (_) => LyricsModel(lib, storage)),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: const Shell()),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      return nav;
    }

    Future<void> shoot(String name) async {
      // Real time for the covers to load.
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 200));
      }
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await b.toImage()).toByteData(format: ui.ImageByteFormat.png);
        File('$out\\$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    addTearDown(tester.view.reset);
    const pc = Size(1280, 860), phone = Size(360, 780);
    var nav = await show(pc, comics);
    await shoot('comics-pc-home');
    nav.selectTab(1);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).hitTestable().first, 'harbour');
    await shoot('comics-pc-search');
    await tester.enterText(find.byType(TextField).hitTestable().first, 'orchard 3');
    await shoot('comics-pc-search-book');
    nav.selectTab(AppNav.comicsTab);
    await shoot('comics-pc');
    nav.openDownloads();
    await shoot('comics-pc-downloads');
    nav.current!.pop();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Downloaded'));
    await shoot('comics-pc-downloaded');
    nav.openComicSeries('s|The Glass Orchard');
    await shoot('comics-pc-series');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    nav = await show(phone, comics);
    await shoot('comics-phone-home');
    nav.selectTab(AppNav.comicsTab);
    await shoot('comics-phone');
    nav.openComicSeries('s|Night Harbour');
    await shoot('comics-phone-series');
    nav.openSettings('comics');
    await shoot('comics-phone-settings');
    nav = await show(phone, ComicsModel(storage));
    nav.selectTab(AppNav.comicsTab);
    await shoot('comics-phone-empty');
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox());
    player.dispose();
    dl.dispose();
    await tester.pump(const Duration(minutes: 1));
  });
}

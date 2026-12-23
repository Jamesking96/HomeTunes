// A show's own page (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 6): a show
// opens a page like a film's, with a card per season; the season with the next episode is picked
// first and its episodes are listed underneath; picking another lists that one's. Season posters
// come from the season's folder or beside the show; the TV keeps its season tabs, with the
// season's poster and a watched button.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/video_scanner.dart' show findSeasonCover;
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_groups.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/video_collection_screen.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/tv/tv_collection_page.dart';
import 'package:hometunes/ui/tv/tv_focus.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory dir;
  late Storage storage;
  late LibraryModel lib;
  late VideoLibraryModel videos;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_show_page');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    lib = LibraryModel(storage);
    videos = VideoLibraryModel(storage, lib);
  });
  tearDown(() async {
    await videos.settle();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  String file(String rel) {
    final f = File(p.joinAll([dir.path, 'vids', ...rel.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    return f.path;
  }

  /// Silo: season 1 has a poster in its folder, season 2 one beside the show, specials none.
  Future<void> scan() async {
    file('TV/Silo/Season 1/Silo S01E01.mkv');
    file('TV/Silo/Season 1/Silo S01E02.mkv');
    file('TV/Silo/Season 1/poster.jpg');
    file('TV/Silo/Season 2/Silo S02E01.mkv');
    file('TV/Silo/season02-poster.jpg');
    file('TV/Silo/Specials/Silo S00E01.mkv');
    file('TV/Silo/poster.jpg');
    file('Clips/Holiday/Beach.mkv');
    file('Clips/Holiday/Dinner.mkv');
    await lib.addVideoFolder(p.join(dir.path, 'vids'));
    await videos.scan();
  }

  Future<void> show(WidgetTester tester, Widget home, {bool tv = false}) async {
    tester.view.physicalSize = tv ? const Size(1920, 1080) : const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider(create: (_) => AppNav()),
      ],
      child: tv
          ? MaterialApp(
              theme: tvTheme(buildTheme(), AppColors.accent),
              builder: (context, child) => TvFocus(enabled: true, sounds: false, child: child!),
              home: Scaffold(body: home),
            )
          : MaterialApp(home: home),
    ));
    await tester.pumpAndSettle();
  }

  VideoItem ep(String name) => videos.collectionNamed('Silo')!.videos.firstWhere((v) => v.title.contains(name) || v.path.contains(name));

  test('which collections open as a show, and season posters', () async {
    await scan();
    expect(opensAsShow(videos.collectionNamed('Silo')!), isTrue);
    expect(opensAsShow(videos.collectionNamed('Holiday')!), isFalse);
    expect(opensAsFilm(videos.collectionNamed('Silo')!), isFalse);
    final silo = videos.collectionNamed('Silo')!;
    String? poster(String heading) => videos.seasonCoverFile(silo.groups.firstWhere((g) => g.$1 == heading).$2);
    expect(poster('Season 1'), p.join(dir.path, 'vids', 'TV', 'Silo', 'Season 1', 'poster.jpg'));
    expect(poster('Season 2'), p.join(dir.path, 'vids', 'TV', 'Silo', 'season02-poster.jpg'));
    expect(poster('Specials'), isNull);
    // A show whose episodes sit straight in its folder: that folder's poster is the show's, not a season's.
    expect(findSeasonCover(p.join(dir.path, 'vids', 'TV', 'Silo'), p.join(dir.path, 'vids', 'TV', 'Silo', 'x.mkv'), 3,
        (d) => Directory(d).listSync().whereType<File>().toList()), isNull);
  });

  test('the background: from the folder, or the one chosen', () async {
    await scan();
    expect(videos.backdropFile(videos.collectionNamed('Silo')!), isNull);
    final art = File(p.join(dir.path, 'vids', 'TV', 'Silo', 'Fanart.JPG'))..writeAsBytesSync([1]);
    await videos.scan();
    var silo = videos.collectionNamed('Silo')!;
    expect(videos.backdropFile(silo), art.path);
    expect(videos.coverFile(silo), endsWith('poster.jpg'));
    // backdrop.jpg comes before fanart.jpg; a film's own "-backdrop" before either.
    File(p.join(dir.path, 'vids', 'TV', 'Silo', 'backdrop.png')).writeAsBytesSync([1]);
    await videos.scan();
    silo = videos.collectionNamed('Silo')!;
    expect(videos.backdropFile(silo), endsWith('backdrop.png'));
    // Chosen in HomeTunes: that one, kept when the show is renamed, until it's taken away.
    await videos.setBackdrop(silo, [1, 2, 3]);
    expect(p.isWithin(videos.customPictureDir, videos.backdropFile(silo)!), isTrue);
    await videos.editCollection(silo, name: 'Silo (2023)');
    silo = videos.collectionNamed('Silo (2023)')!;
    expect(videos.hasOwnBackdrop(silo), isTrue);
    await videos.setBackdrop(silo, null);
    expect(videos.backdropFile(silo), endsWith('backdrop.png'));
  });

  testWidgets('a folder of clips on a phone: its name and details have the full width', (tester) async {
    await tester.runAsync(scan);
    await show(tester, const SizedBox());
    tester.view.physicalSize = const Size(360, 780);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider(create: (_) => AppNav()),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CollectionContentsPanel(collection: videos.collectionNamed('Holiday')!, onClose: () {}),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final details = tester.getRect(find.textContaining('2 videos').first);
    expect(details.height, lessThan(45)); // one or two lines, not a letter to a line
    expect(tester.getRect(find.byKey(const ValueKey('panel-play'))).top, greaterThanOrEqualTo(details.bottom));
    expect(tester.getRect(find.byKey(const ValueKey('panel-close'))).top, lessThan(details.bottom));
  });

  testWidgets('a show opens its own page: season cards, the next one\'s episodes listed, others on a tap', (tester) async {
    await tester.runAsync(scan);
    final silo = videos.collectionNamed('Silo')!;
    // Season 1 watched, season 2 part way in.
    await tester.runAsync(() async {
      await videos.setWatched([ep('S01E01').id, ep('S01E02').id], true);
      videos.savePlace(ep('S02E01').id, const Duration(minutes: 12, seconds: 40), const Duration(minutes: 50));
    });
    await show(tester, VideoCollectionScreen(name: silo.key));
    expect(find.byKey(const ValueKey('show-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('film-page')), findsNothing);
    expect(find.text('Continue S2 E1 from 12:40'), findsOneWidget);
    expect(find.textContaining('2 seasons'), findsOneWidget);
    expect(find.text('2 of 4 watched'), findsOneWidget);
    expect(find.byKey(const ValueKey('season-card:Season 1')), findsOneWidget);
    expect(find.byKey(const ValueKey('season-card:Season 2')), findsOneWidget);
    expect(find.byKey(const ValueKey('season-card:Specials')), findsOneWidget);
    // Season 2 has the next episode: it's picked, and its episode is listed.
    expect(find.textContaining('Season 2  (1)'), findsOneWidget);
    expect(find.byKey(ValueKey('episode-row:${ep('S02E01').id}')), findsOneWidget);
    expect(find.byKey(ValueKey('episode-row:${ep('S01E01').id}')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('season-card:Season 1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Season 1  (2)'), findsOneWidget);
    expect(find.byKey(ValueKey('episode-row:${ep('S01E01').id}')), findsOneWidget);
    expect(find.byKey(ValueKey('episode-row:${ep('S02E01').id}')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('show-watched-all')));
    await tester.pumpAndSettle();
    expect(silo.main.every((v) => videos.placeOf(v.id)?.watched ?? false), isTrue);
    expect(find.text('All watched'), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a folder of clips keeps the usual page', (tester) async {
    await tester.runAsync(scan);
    await show(tester, VideoCollectionScreen(name: videos.collectionNamed('Holiday')!.key));
    expect(find.byKey(const ValueKey('show-page')), findsNothing);
    expect(find.text('Mark all as watched'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV: a show keeps its season tabs, with years, episodes, Continue from and watched', (tester) async {
    await tester.runAsync(scan);
    final silo = videos.collectionNamed('Silo')!;
    await tester.runAsync(() async => videos.savePlace(ep('S01E02').id, const Duration(minutes: 5), const Duration(minutes: 50)));
    await show(tester, TvCollectionPage(name: silo.key), tv: true);
    expect(find.text('Continue S1 E2 from 5:00'), findsOneWidget);
    expect(find.text('Not started'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-show-watched')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tv-show-watched')));
    await tester.pumpAndSettle();
    expect(silo.main.every((v) => videos.placeOf(v.id)?.watched ?? false), isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}

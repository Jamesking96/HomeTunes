// A film's own page (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 2): a film
// (or one film in parts) opens a film page, not a show's page with one "episode"; Play / Continue
// from, Start over, watched, favourite, its film collections, parts and extras; a show keeps its
// usual page; the TV has its own film page with Play focused first.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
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
    dir = Directory.systemTemp.createTempSync('hometunes_film_page');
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

  /// A film with a trailer, and a show.
  Future<void> scan() async {
    void file(String rel) => File(p.joinAll([dir.path, 'vids', ...rel.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);
    file('Films/Snatch (2000)/Snatch (2000).mkv');
    file('Films/Snatch (2000)/Extras/Trailer.mkv');
    file('TV/Silo/Season 1/Silo S01E01.mkv');
    file('TV/Silo/Season 1/Silo S01E02.mkv');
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

  test('which collections open as a film', () async {
    await scan();
    expect(opensAsFilm(videos.collectionNamed('Snatch')!), isTrue);
    expect(opensAsFilm(videos.collectionNamed('Silo')!), isFalse);
    // One film in two parts, from a server.
    VideoItem part(String id) => VideoItem(
        id: 'jf:den:$id', path: 'jellyfin://den/$id.mkv', title: 'Kill Bill', collection: 'Kill Bill', category: 'Films', year: 2003);
    videos.setServerVideos('den', [part('a'), part('b')]);
    final kb = videos.collectionNamed('Kill Bill')!;
    expect(isFilm(kb), isFalse);
    expect(opensAsFilm(kb), isTrue);
  });

  testWidgets('a film opens its own page: play, watched, favourite, collections and extras', (tester) async {
    await tester.runAsync(scan);
    final snatch = videos.collectionNamed('Snatch')!;
    final film = snatch.main.single;
    final g = videos.groups.create('Guy Ritchie', [snatch]);
    await show(tester, VideoCollectionScreen(name: snatch.key));
    expect(find.byKey(const ValueKey('film-page')), findsOneWidget);
    expect(find.text('Play'), findsOneWidget);
    expect(find.byKey(const ValueKey('film-start-over')), findsNothing);
    expect(find.text('In your collections'), findsOneWidget);
    expect(find.byKey(ValueKey('film-group:${g.id}')), findsOneWidget);
    expect(find.text('Extras'), findsOneWidget);
    expect(find.byKey(ValueKey('film-video:${snatch.videos.firstWhere((v) => v.extra).id}')), findsOneWidget);
    // No season headings or episode rows.
    expect(find.text('Episodes'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('film-favourite')));
    await tester.pumpAndSettle();
    expect(videos.isFavourite(snatch), isTrue);

    // Part way in: Continue from, how far, and Start over.
    videos.savePlace(film.id, const Duration(minutes: 30), const Duration(minutes: 102));
    await tester.pumpAndSettle();
    expect(find.text('Continue from 30:00'), findsOneWidget);
    expect(find.byKey(const ValueKey('film-progress')), findsOneWidget);
    expect(find.text('1 hr 12 min left'), findsOneWidget);
    expect(find.byKey(const ValueKey('film-start-over')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('film-watched')));
    await tester.pumpAndSettle();
    expect(videos.placeOf(film.id)?.watched, isTrue);
    expect(find.byTooltip('Mark as not watched'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a show doesn\'t get the film page (it has its own, Part 6)', (tester) async {
    await tester.runAsync(scan);
    await show(tester, VideoCollectionScreen(name: videos.collectionNamed('Silo')!.key));
    expect(find.byKey(const ValueKey('film-page')), findsNothing);
    expect(find.byKey(const ValueKey('show-page')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one film in parts lists its parts', (tester) async {
    VideoItem part(String id, String title) => VideoItem(
        id: 'jf:den:$id', path: 'jellyfin://den/$id.mkv', title: title, collection: 'Kill Bill', category: 'Films', year: 2003);
    await tester.runAsync(() async => videos.setServerVideos('den', [part('a', 'Kill Bill part 1'), part('b', 'Kill Bill part 2')]));
    final kb = videos.collectionNamed('Kill Bill')!;
    await show(tester, VideoCollectionScreen(name: kb.key));
    expect(find.byKey(const ValueKey('film-page')), findsOneWidget);
    expect(find.text('Parts'), findsOneWidget);
    expect(find.byKey(const ValueKey('film-video:jf:den:a')), findsOneWidget);
    expect(find.byKey(const ValueKey('film-video:jf:den:b')), findsOneWidget);
    // Not a single film, so it can't go in a film collection.
    expect(find.text('In your collections'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV: a film has its own page, with Play focused first', (tester) async {
    await tester.runAsync(scan);
    final snatch = videos.collectionNamed('Snatch')!;
    await show(tester, TvCollectionPage(name: snatch.key), tv: true);
    final play = find.byKey(const ValueKey('tv-film-play'));
    expect(play, findsOneWidget);
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(focused, isNotNull);
    var onPlay = focused!.widget.key == const ValueKey('tv-film-play');
    focused.visitAncestorElements((e) {
      if (e.widget.key == const ValueKey('tv-film-play')) onPlay = true;
      return !onPlay;
    });
    expect(onPlay, isTrue, reason: 'Play has the focus when the page opens');
    // The trailer is a row; OK on Watched marks it.
    expect(find.byKey(ValueKey('tv-episode:${snatch.videos.firstWhere((v) => v.extra).id}')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tv-film-watched')));
    await tester.pumpAndSettle();
    expect(videos.placeOf(snatch.main.single.id)?.watched, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}

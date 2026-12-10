// A collection's page: each season folds up from its heading, and the contents chips (pinned at
// the top) jump straight to a season, opening it if it was folded.
import 'dart:io';

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/video_collection_screen.dart';
import 'package:hometunes/ui/screens/videos_screen.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  late Directory dir;
  late LibraryModel lib;
  late VideoLibraryModel videos;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_collection_page');
    final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    lib = LibraryModel(storage);
    videos = VideoLibraryModel(storage, lib);
  });
  tearDown(() async {
    await videos.settle();
    dir.deleteSync(recursive: true);
  });

  testWidgets('a show lists a card per season, and a card lists its episodes', (tester) async {
    final show = p.join(dir.path, 'vids', 'TV', 'Silo');
    for (var s = 1; s <= 3; s++) {
      final season = Directory(p.join(show, 'Season $s'))..createSync(recursive: true);
      for (var e = 1; e <= 8; e++) {
        File(p.join(season.path, 'Silo S0${s}E${e.toString().padLeft(2, '0')}.mkv')).writeAsBytesSync([1]);
      }
    }
    File(p.join((Directory(p.join(show, 'Extras'))..createSync()).path, 'Behind the scenes.mkv')).writeAsBytesSync([1]);
    await tester.runAsync(() async {
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
    });
    tester.view.physicalSize = const Size(1100, 1600); // a show's page: the episodes under the season cards
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider(create: (_) => AppNav()),
      ],
      child: const MaterialApp(home: VideoCollectionScreen(name: 'Silo')),
    ));
    await tester.pumpAndSettle();

    // A show's page (media redesign Part 6): a card for each season and the extras; the first
    // season's episodes are listed, and a card lists its own.
    for (final h in ['Season 1', 'Season 2', 'Season 3', 'Extras']) {
      expect(find.byKey(ValueKey('season-card:$h')), findsOneWidget, reason: h);
    }
    expect(find.textContaining('S1 E1', findRichText: true), findsOneWidget);
    expect(find.textContaining('S3 E1', findRichText: true), findsNothing);
    await tester.tap(find.byKey(const ValueKey('season-card:Season 3')));
    await tester.pumpAndSettle();
    expect(find.textContaining('S3 E1', findRichText: true), findsOneWidget);
    expect(find.textContaining('S1 E1', findRichText: true), findsNothing);
    await tester.drag(find.byKey(const ValueKey('show-seasons')), const Offset(-400, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('season-card:Extras')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Behind the scenes', findRichText: true), findsWidgets);
  });

  testWidgets('Collections tab: a tap opens the contents under the row; right-click › Select edits several', (tester) async {
    for (final show in ['Silo', 'Severance']) {
      for (var s = 1; s <= 2; s++) {
        final season = Directory(p.join(dir.path, 'vids', 'TV', show, 'Season $s'))..createSync(recursive: true);
        for (var e = 1; e <= 3; e++) {
          File(p.join(season.path, '$show S0${s}E0$e.mkv')).writeAsBytesSync([1]);
        }
      }
    }
    await tester.runAsync(() async {
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
    });
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nav = AppNav();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: videos),
        ChangeNotifierProvider.value(value: nav),
      ],
      child: const MaterialApp(home: VideosScreen()),
    ));
    await tester.pumpAndSettle();

    // A tap on a show opens its own page (media redesign Part 6), not the contents under the row.
    await tester.tap(find.widgetWithText(CollectionCard, 'Silo'));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionContentsPanel), findsNothing);

    // Right-click › Select, then tap the other one too: the selection bar edits both.
    await tester.tap(find.widgetWithText(CollectionCard, 'Silo'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Open collection page'), findsOneWidget);
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CollectionCard, 'Severance'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit 2 collections'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('collections-genre')), 'Drama');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await videos.settle();
    });
    await tester.pumpAndSettle();
    expect(videos.collections.every((c) => c.genre == 'Drama' && c.videos.every((v) => v.genre == 'Drama')), isTrue);
    expect(videos.collections.map((c) => c.category).toSet(), {'TV'}); // left as it was
  });
}

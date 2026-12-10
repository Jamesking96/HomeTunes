// Empty means empty (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 3). The user:
// "When I remove a Album name or Collection name from a medias detail panel is should be left
// empty and not revert to the default unless I press a button to revert parts of the details to
// the default." An emptied album is saved as cleared and the song is listed under its artist's
// "No album"; an emptied collection stays empty (a film stands alone, an episode goes under
// "No collection"); ↶ beside a box puts back just that box's file value.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/models/track_edit.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_index.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/selection_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/edit_details.dart';
import 'package:hometunes/ui/screens/edit_video.dart';
import 'package:provider/provider.dart';

import 'idle_player.dart';

Track song(String id, String album, {String artist = 'Tidewater', int? year, String? genre}) => Track(
      id: 'local:/m/$id.mp3',
      source: TrackSource.local,
      title: id,
      artist: artist,
      album: album,
      albumArtist: artist,
      year: year,
      genre: genre,
      duration: const Duration(minutes: 3),
      path: '/m/$id.mp3',
    );

VideoItem video(String id, {String collection = 'Silo', int? season, int? episode, String title = 'Freedom Day'}) => VideoItem(
      id: 'jf:den:$id',
      path: 'jellyfin://den/$id.mkv',
      title: title,
      collection: collection,
      category: season == null ? 'Films' : 'TV',
      season: season,
      episode: episode,
    );

void main() {
  group('the edits themselves', () {
    test('an emptied album is cleared, kept through saving, and shows as no album', () {
      final t = song('a1', 'Harbour Lights');
      const edit = TrackEdit(cleared: {'album'});
      expect(edit.applyTo(t).album, '');
      expect(edit.normalizedAgainst(t).cleared, {'album'});
      expect(TrackEdit.fromJson(edit.toJson()).cleared, {'album'});
      // Clearing an album the file doesn't have changes nothing.
      expect(edit.normalizedAgainst(song('a1', '')).isEmpty, isTrue);
      // A new album name replaces the clearing, and clearing replaces a name.
      expect(edit.mergedWith(const TrackEdit(album: 'Lighthouse')).applyTo(t).album, 'Lighthouse');
      expect(const TrackEdit(album: 'Lighthouse').mergedWith(edit).applyTo(t).album, '');
      expect(edit.applyTo(t).artistAndAlbum, 'Tidewater');
      expect(t.artistAndAlbum, 'Tidewater · Harbour Lights');
    });

    test('songs with no album are one "No album" per artist', () {
      final albums = groupAlbums([
        song('a1', ''),
        song('a2', ''),
        song('b1', '', artist: 'Mira Olsen'),
        song('c1', 'Harbour Lights'),
      ]);
      final none = [for (final a in albums) if (a.title == noAlbumTitle) a];
      expect(none.length, 2);
      expect({for (final a in none) a.artist}, {'Tidewater', 'Mira Olsen'});
      expect(none.firstWhere((a) => a.artist == 'Tidewater').tracks.length, 2);
    });

    test('an emptied collection: a film stands alone, an episode goes under "No collection"', () {
      final film = video('f', collection: 'Dune', title: 'Dune');
      final ep = video('e', season: 1, episode: 2);
      final filmEdit = VideoEdit.fromForm(film, title: 'Dune', collection: '', year: null, genre: '', description: '');
      expect(filmEdit.cleared, contains('collection'));
      expect(filmEdit.applyTo(film).collection, 'Dune');
      final epEdit = VideoEdit.fromForm(ep,
          title: ep.title, collection: '  ', year: null, genre: '', description: '', season: 1, episode: 2, seasonKnown: true);
      expect(epEdit.applyTo(ep).collection, noCollectionName);
      expect(VideoEdit.fromJson(epEdit.toJson()).cleared, contains('collection'));
      // Typing a name again replaces the clearing; clearing in Edit several does too.
      expect(epEdit.merge(collection: 'Wool').applyTo(ep).collection, 'Wool');
      expect(const VideoEdit(collection: 'Wool').merge(clear: {'collection'}).applyTo(ep).collection, noCollectionName);
    });
  });

  group('the song editor', () {
    late Directory dir;
    late LibraryModel lib;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('hometunes_empty');
      final storage = Storage.at(dir);
      await storage.write('library.json', {
        'local': [
          song('a1', 'Harbour Lights', year: 2001, genre: 'Folk').toJson(),
          song('a2', 'Harbour Lights', year: 2001, genre: 'Folk').toJson(),
          song('b1', 'Night Ferry', year: 2004).toJson(),
        ],
        'remote': [],
        'missing': [],
      });
      lib = LibraryModel(storage);
      await lib.load();
    });
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      dir.deleteSync(recursive: true);
    });

    Future<void> pump(WidgetTester tester, Future<bool> Function(BuildContext) open) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          idlePlayerProvider(),
          ...libraryProviders(lib),
          ChangeNotifierProvider(create: (_) => SelectionModel()),
          ChangeNotifierProvider(create: (_) => AppNav()),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(body: Center(child: TextButton(onPressed: () => open(context), child: const Text('open')))),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.text('Save'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (var i = 0; i < 50 && find.text('Save').evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
    }

    Album album(String title, [String artist = 'Tidewater']) =>
        lib.albums.firstWhere((a) => a.title == title && a.artist == artist);
    Track track(String title) => lib.tracks.firstWhere((t) => t.title == title);

    testWidgets('one song: an emptied album stays empty, and ↶ puts the file\'s back', (tester) async {
      await pump(tester, (c) => showEditDetails(c, [track('a1')]));
      final box = find.widgetWithText(TextField, 'Album');
      await tester.enterText(box, '');
      await tester.pump();
      // The file's value is offered back.
      expect(find.text('In file: Harbour Lights'), findsOneWidget);
      expect(find.byKey(const ValueKey('revert-album')), findsOneWidget);
      await save(tester);
      expect(track('a1').album, '');
      expect(album(noAlbumTitle).tracks.map((t) => t.title), ['a1']);
      expect(album('Harbour Lights').tracks.map((t) => t.title), ['a2']);

      // Opened again: the box is empty (not the file's album), with ↶ to put it back.
      await pump(tester, (c) => showEditDetails(c, [track('a1')]));
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Album')).controller!.text, '');
      await tester.tap(find.byKey(const ValueKey('revert-album')));
      await tester.pump();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Album')).controller!.text, 'Harbour Lights');
      expect(find.byKey(const ValueKey('revert-album')), findsNothing);
      await save(tester);
      expect(track('a1').album, 'Harbour Lights');
      expect(lib.isEdited(track('a1').id), isFalse);
    });

    testWidgets('one song: ↶ puts back one box, the others keep their changes', (tester) async {
      await pump(tester, (c) => showEditDetails(c, [track('b1')]));
      await tester.enterText(find.widgetWithText(TextField, 'Year'), '1999');
      await tester.enterText(find.widgetWithText(TextField, 'Genre'), 'Jazz');
      await tester.pump();
      await tester.ensureVisible(find.byKey(const ValueKey('revert-year')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('revert-year')));
      await tester.pump();
      await save(tester);
      expect(track('b1').year, 2004);
      expect(track('b1').genre, 'Jazz');
    });

    testWidgets('an album: emptying its name puts all its songs under No album', (tester) async {
      await pump(tester, (c) => showEditDetails(c, album('Harbour Lights').tracks, album: true));
      await tester.enterText(find.widgetWithText(TextField, 'Album'), '');
      await tester.pump();
      await save(tester);
      expect(lib.albums.where((a) => a.title == 'Harbour Lights'), isEmpty);
      expect(album(noAlbumTitle).tracks.map((t) => t.title).toSet(), {'a1', 'a2'});
    });
  });

  group('the video editor', () {
    late Directory dir;
    late LibraryModel lib;
    late VideoLibraryModel videos;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('hometunes_empty_videos');
      final storage = Storage.at(dir);
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
    });
    tearDown(() async {
      await videos.settle();
      await Future<void>.delayed(const Duration(milliseconds: 150));
      dir.deleteSync(recursive: true);
    });

    Future<void> open(WidgetTester tester, String id) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: videos),
          ChangeNotifierProvider(create: (_) => AppNav()),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(onPressed: () => showEditVideos(context, [videos.byId(id)!]), child: const Text('open'))),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.runAsync(() async {
        await tester.tap(find.text('Save'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
    }

    testWidgets('an emptied collection stays empty, and ↶ puts the file\'s back', (tester) async {
      await tester.runAsync(() async => videos.setServerVideos('den', [video('e1', season: 1, episode: 1), video('e2', season: 1, episode: 2)]));
      await open(tester, 'jf:den:e1');
      final box = find.byKey(const ValueKey('video-collection'));
      await tester.enterText(box, '');
      await tester.pump();
      expect(find.text('Empty: listed under "$noCollectionName"'), findsOneWidget);
      await save(tester);
      expect(videos.byId('jf:den:e1')!.collection, noCollectionName);
      expect(videos.collectionNamed('Silo')!.videos.map((v) => v.id), ['jf:den:e2']);

      await open(tester, 'jf:den:e1');
      expect(tester.widget<TextField>(box).controller!.text, '');
      await tester.tap(find.byKey(const ValueKey('revert-collection')));
      await tester.pump();
      expect(tester.widget<TextField>(box).controller!.text, 'Silo');
      await save(tester);
      expect(videos.byId('jf:den:e1')!.collection, 'Silo');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500))); // saved
    });
  });
}

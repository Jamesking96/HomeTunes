// Ratings and extra details (Part 7, 10 Dec 2026; plan: claude/14_RATINGS_AND_NFO_PLAN.md):
// read from Kodi- and Jellyfin-style .nfo files and from Jellyfin, kept through videos.json, and
// shown on the film and show pages and the episode rows.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/video_nfo.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/server_videos.dart' show jellyfinInfo;
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/video_collection_screen.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

const kodiMovie = '''<?xml version="1.0" encoding="UTF-8"?>
<movie>
  <title>The Thing</title>
  <originaltitle>The Thing</originaltitle>
  <ratings>
    <rating name="themoviedb" max="10"><value>7.9</value><votes>6000</votes></rating>
    <rating name="imdb" max="10" default="true"><value>8.2</value><votes>500000</votes></rating>
    <rating name="tomatometerallcritics" max="100"><value>84</value></rating>
  </ratings>
  <tagline>Man is the warmest place to hide.</tagline>
  <studio>Universal Pictures</studio>
  <studio>Turman-Foster Company</studio>
  <director>John Carpenter</director>
  <credits>Bill Lancaster</credits>
  <premiered>1982-06-25</premiered>
  <uniqueid type="imdb" default="true">tt0084787</uniqueid>
  <uniqueid type="tmdb">1091</uniqueid>
  <actor><name>Kurt Russell</name><role>MacReady</role><thumb>https://example.com/k.jpg</thumb></actor>
  <actor><name>Wilford Brimley</name><role>Blair</role></actor>
</movie>''';

const jellyfinEpisode = '''<episodedetails>
  <title>Freedom Day</title>
  <rating>8.4</rating>
  <criticrating>91</criticrating>
  <imdbid>tt14688458</imdbid>
  <aired>2023-05-05</aired>
  <director>Morten Tyldum</director>
</episodedetails>''';

void main() {
  test('.nfo files: Kodi\'s <ratings>, Jellyfin\'s <rating> and <criticrating>, and the details', () {
    final film = parseNfo(kodiMovie).info!;
    expect(film.audience, 8.2); // the default (IMDb) one
    expect(film.critics, 84);
    expect(film.tagline, 'Man is the warmest place to hide.');
    expect(film.studios, ['Universal Pictures', 'Turman-Foster Company']);
    expect(film.directors, ['John Carpenter']);
    expect(film.writers, ['Bill Lancaster']);
    expect(film.originalTitle, 'The Thing');
    expect(film.premiered, '1982-06-25');
    expect(film.imdbId, 'tt0084787');
    expect(film.tmdbId, '1091');
    expect(film.cast.map((c) => '${c.name}/${c.role}'), ['Kurt Russell/MacReady', 'Wilford Brimley/Blair']);

    final ep = parseNfo(jellyfinEpisode).info!;
    expect(ep.audience, 8.4);
    expect(ep.critics, 91);
    expect(ep.imdbId, 'tt14688458');
    expect(ep.premiered, '2023-05-05');
    expect(parseNfo('<movie><title>X</title></movie>').info, isNull);
    expect(parseNfo('<movie><rating>0</rating></movie>').info, isNull); // 0 is "not rated"
  });

  test('Jellyfin: ratings, tagline, studios, people with photos, ids', () {
    final photos = <String>[];
    final info = jellyfinInfo({
      'Name': 'Dune',
      'OriginalTitle': 'Dune: Part One',
      'CommunityRating': 7.78,
      'CriticRating': 83,
      'Taglines': ['It begins.'],
      'Studios': [
        {'Name': 'Legendary Pictures'}
      ],
      'PremiereDate': '2021-09-15T00:00:00.0000000Z',
      'ProviderIds': {'Imdb': 'tt1160419', 'Tmdb': '438631'},
      'People': [
        {'Name': 'Timothée Chalamet', 'Role': 'Paul Atreides', 'Type': 'Actor', 'Id': 'p1', 'PrimaryImageTag': 't1'},
        {'Name': 'Zendaya', 'Role': 'Chani', 'Type': 'Actor', 'Id': 'p2'},
        {'Name': 'Denis Villeneuve', 'Type': 'Director', 'Id': 'p3'},
        {'Name': 'Jon Spaihts', 'Type': 'Writer', 'Id': 'p4'},
      ],
    }, (person, tag) {
      photos.add('$person/$tag');
      return '/art/$person.jpg';
    })!;
    expect(info.audience, 7.8);
    expect(info.critics, 83);
    expect(info.tagline, 'It begins.');
    expect(info.studios, ['Legendary Pictures']);
    expect(info.directors, ['Denis Villeneuve']);
    expect(info.writers, ['Jon Spaihts']);
    expect(info.originalTitle, 'Dune: Part One');
    expect(info.premiered, '2021-09-15');
    expect(info.imdbId, 'tt1160419');
    expect(info.tmdbId, '438631');
    expect(info.cast.map((c) => c.name), ['Timothée Chalamet', 'Zendaya']);
    expect(info.cast.first.photo, '/art/p1.jpg');
    expect(info.cast.last.photo, isNull);
    expect(photos, ['p1/t1']);
    expect(jellyfinInfo({'Name': 'X', 'OriginalTitle': 'x', 'CommunityRating': 0}, (_, _) => ''), isNull);
  });

  test('kept in videos.json', () {
    final v = VideoItem(
      id: 'a',
      path: '/v/a.mkv',
      title: 'A',
      collection: 'A',
      info: const VideoInfo(audience: 7.5, cast: [CastMember('Someone', role: 'Them')]),
      showInfo: const VideoInfo(critics: 90),
    );
    final back = VideoItem.fromJson(v.toJson());
    expect(back.info, v.info);
    expect(back.showInfo!.critics, 90);
    expect(back.withPictures(thumb: '/t.jpg').info, v.info);
  });

  group('pages', () {
    late Directory dir;
    late LibraryModel lib;
    late VideoLibraryModel videos;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('hometunes_video_info');
      final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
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

    Future<void> pump(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: videos),
          ChangeNotifierProvider(create: (_) => AppNav()),
        ],
        child: MaterialApp(home: home),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a film\'s page: ratings, tagline, cast and details from its .nfo', (tester) async {
      await tester.runAsync(() async {
        final folder = Directory(p.join(dir.path, 'vids', 'Films', 'The Thing (1982)'))..createSync(recursive: true);
        File(p.join(folder.path, 'The Thing (1982).mkv')).writeAsBytesSync([1]);
        File(p.join(folder.path, 'The Thing (1982).nfo')).writeAsStringSync(kodiMovie);
        await lib.addVideoFolder(p.join(dir.path, 'vids'));
        await videos.scan();
      });
      await pump(tester, VideoCollectionScreen(name: videos.collectionNamed('The Thing')!.key));
      expect(find.byKey(const ValueKey('film-page')), findsOneWidget);
      expect(find.text('8.2'), findsOneWidget);
      expect(find.text('84%'), findsOneWidget);
      expect(find.text('Man is the warmest place to hide.'), findsOneWidget);
      expect(find.text('Kurt Russell'), findsOneWidget);
      expect(find.text('MacReady'), findsOneWidget);
      expect(find.text('John Carpenter'), findsOneWidget);
      expect(find.text('25 Jun 1982'), findsOneWidget);
      expect(find.byKey(const ValueKey('info-link:IMDb')), findsOneWidget);
      expect(find.byKey(const ValueKey('info-link:TMDb')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('Edit collection › Ratings and details: typed, checked, saved, and ↶ puts one back', (tester) async {
      VideoItem ep(int e) => VideoItem(
            id: 'jf:den:$e',
            path: 'jellyfin://den/$e.mkv',
            title: 'Episode $e',
            collection: 'Silo',
            category: 'TV',
            season: 1,
            episode: e,
            showInfo: const VideoInfo(audience: 8.1, tagline: 'Old line'),
          );
      await tester.runAsync(() async => videos.setServerVideos('den', [ep(1), ep(2)]));
      final silo = videos.collectionNamed('Silo')!;
      await pump(tester, Builder(builder: (context) => TextButton(onPressed: () => showEditCollection(context, silo), child: const Text('open'))));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('info-section')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('info-audience')), '11');
      await tester.enterText(find.byKey(const ValueKey('info-tagline')), 'New line');
      await tester.enterText(find.byKey(const ValueKey('info-cast')), 'Rebecca Ferguson as Juliette\nCommon');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('A score from 0.1 to 10, like 7.8'), findsOneWidget);
      // ↶ puts the audience score back to what the server says.
      await tester.tap(find.byKey(const ValueKey('revert-info-audience')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Save'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      final info = videos.collectionInfo(videos.collectionNamed('Silo')!)!;
      expect(info.audience, 8.1);
      expect(info.tagline, 'New line');
      expect(info.cast.map((c) => '${c.name}/${c.role}'), ['Rebecca Ferguson/Juliette', 'Common/null']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a show\'s page: the show\'s ratings, and each episode\'s on its row', (tester) async {
      VideoItem ep(int e, double score) => VideoItem(
            id: 'jf:den:$e',
            path: 'jellyfin://den/$e.mkv',
            title: 'Episode $e',
            collection: 'Silo',
            category: 'TV',
            season: 1,
            episode: e,
            info: VideoInfo(audience: score),
            showInfo: const VideoInfo(
                audience: 8.1, critics: 88, tagline: 'Bound by the past.', cast: [CastMember('Rebecca Ferguson', role: 'Juliette')]),
          );
      await tester.runAsync(() async => videos.setServerVideos('den', [ep(1, 8.4), ep(2, 7.9)]));
      await pump(tester, VideoCollectionScreen(name: videos.collectionNamed('Silo')!.key));
      expect(find.byKey(const ValueKey('show-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('ratings-line')), findsOneWidget);
      expect(find.text('88%'), findsOneWidget);
      expect(find.text('Bound by the past.'), findsOneWidget);
      expect(find.text('Rebecca Ferguson'), findsOneWidget);
      expect(find.textContaining('8.4/10'), findsOneWidget);
      expect(find.textContaining('7.9/10'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}

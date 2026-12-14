// Part 8 step 1 (14 Dec 2026): choosing which Jellyfin playlists are pulled. A pretend Jellyfin
// (http's MockClient) with song, video and mixed playlists: the list is asked as the signed-in
// user, nothing is ticked at first, ticking reads a playlist's items in its own order (straight
// away, without reading the whole server), playlists that turn up later are New until Playlists…
// is closed, deleted ones lose their tick, the ticks are kept, and each profile has its own.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/server_music.dart';
import 'package:hometunes/state/server_playlists.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/screens/settings/server_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class FakeServer {
  final requests = <http.Request>[];

  /// The playlists the signed-in user may see: id → (name, MediaType, public, items).
  final lists = <String, ({String name, String type, bool public, List<Map<String, dynamic>> items})>{
    'pl1': (
      name: 'Road trip',
      type: 'Audio',
      public: false,
      items: [
        {'Id': 's2', 'Type': 'Audio', 'Name': 'Go Your Own Way'},
        {'Id': 's1', 'Type': 'Audio', 'Name': 'Dreams'},
      ],
    ),
    'pl2': (
      name: 'Workouts',
      type: 'Video',
      public: true,
      items: [
        {'Id': 'v1', 'Type': 'MusicVideo', 'Name': 'Warm up'},
        {'Id': 'v2', 'Type': 'Movie', 'Name': 'Rocky'},
      ],
    ),
  };

  /// The libraries the signed-in user may open.
  final views = <Map<String, dynamic>>[
    {'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'},
  ];

  late final client = MockClient((r) async {
    requests.add(r);
    final path = r.url.path;
    http.Response json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
    if (path == '/Users/AuthenticateByName') {
      return json({'AccessToken': 'tok1', 'User': {'Id': 'user1'}, 'ServerId': 'srv'});
    }
    if (!(r.headers['Authorization'] ?? '').contains('tok1')) return http.Response('', 401);
    if (path == '/UserViews') return json({'Items': views});
    if (path == '/Items') {
      if (r.url.queryParameters['includeItemTypes'] == 'Playlist' && r.url.queryParameters['userId'] == 'user1') {
        return json({
          'Items': [
            for (final e in lists.entries)
              {'Id': e.key, 'Type': 'Playlist', 'Name': e.value.name, 'MediaType': e.value.type, 'ChildCount': e.value.items.length},
          ],
        });
      }
      final parent = r.url.queryParameters['parentId'];
      final types = (r.url.queryParameters['includeItemTypes'] ?? '').split(',');
      final found = [
        if (parent == 'films' && types.contains('Movie')) {'Id': 'f1', 'Type': 'Movie', 'Name': 'Rocky', 'Container': 'mkv'},
        if (parent == 'mv' && types.contains('MusicVideo')) {'Id': 'm1', 'Type': 'MusicVideo', 'Name': 'Thriller', 'Container': 'mp4'},
      ];
      return json({'Items': found, 'TotalRecordCount': found.length});
    }
    final one = RegExp(r'^/Playlists/([^/]+)$').firstMatch(path);
    if (one != null) {
      final l = lists[one[1]];
      return l == null ? http.Response('', 404) : json({'OpenAccess': l.public, 'Shares': [], 'ItemIds': []});
    }
    final items = RegExp(r'^/Playlists/([^/]+)/Items$').firstMatch(path);
    if (items != null) {
      final l = lists[items[1]];
      if (l == null) return http.Response('', 404);
      return json({'Items': l.items, 'TotalRecordCount': l.items.length});
    }
    return http.Response('', 404);
  });
}

void main() {
  late Directory dir;
  late Storage storage;
  late ServersModel servers;
  late ServerVideosModel jf;
  late JellyfinMusic music;
  late JellyfinPlaylists lists;
  late VideoLibraryModel videos;
  late ServerEntry entry;
  late FakeServer server;

  Future<void> start({Set<MediaKind> uses = const {MediaKind.music}}) async {
    dir = Directory.systemTemp.createTempSync('hometunes_jf_playlists');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    final secrets = MemorySecretStore();
    final lib = LibraryModel(storage, secrets: secrets);
    await lib.load();
    servers = ServersModel(storage, lib);
    videos = VideoLibraryModel(storage, lib);
    server = FakeServer();
    entry = await servers.add(
      type: ServerType.jellyfin,
      name: 'Den',
      url: 'http://10.0.0.5:8096',
      username: 'james',
      password: 'sesame',
      uses: uses,
    );
    jf = ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets, httpClient: () => server.client);
    music = JellyfinMusic(storage: storage, library: lib, servers: servers, host: jf, artDir: storage.artDir);
    lists = JellyfinPlaylists(storage: storage, servers: servers, host: jf);
    jf.music = music;
    jf.playlists = lists;
    await jf.load();
    await music.load();
    await lists.load();
  }

  tearDown(() async {
    lists.dispose();
    music.dispose();
    jf.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a sync lists the playlists the account may see, asked as that user, none ticked or new', () async {
    await start();
    await jf.sync(entry);
    final all = lists.playlistsOf(entry);
    expect([for (final x in all) x.name], ['Road trip', 'Workouts']);
    expect(all[0].kind, PlaylistKind.songs);
    expect(all[1].kind, PlaylistKind.videos);
    expect(all[0].summary, 'Songs · 2 items · Private');
    expect(all[1].summary, 'Videos · 2 items · Public');
    expect(lists.chosen, isEmpty);
    expect(lists.newCount(entry), 0);
    final asked = server.requests.where((r) => r.url.queryParameters['includeItemTypes'] == 'Playlist').single;
    expect(asked.url.queryParameters['userId'], 'user1');
    expect(asked.url.toString(), isNot(contains('tok1')));
    // No playlist's items are read until it's ticked.
    expect(server.requests.where((r) => r.url.path.endsWith('/Items') && r.url.path.startsWith('/Playlists')), isEmpty);
    expect(lists.statusFor(entry), startsWith('2 playlists · 0 ticked'));
  });

  test('ticking reads the items in the playlist\'s order straight away; unticking forgets them', () async {
    await start();
    await jf.sync(entry);
    final before = server.requests.length;
    await lists.setChosen(entry, ['pl1'], true);
    expect([for (final i in lists.itemsOf(entry, 'pl1')) i.id], ['s2', 's1']);
    expect(lists.itemsOf(entry, 'pl1').every((i) => i.isSong), isTrue);
    // Only the playlist was read, not the whole server.
    expect(server.requests.skip(before).map((r) => r.url.path), ['/Playlists/pl1/Items']);
    expect(lists.chosen.single.playlist.name, 'Road trip');

    await lists.setChosen(entry, ['pl2'], true);
    expect(lists.itemsOf(entry, 'pl2').every((i) => i.isVideo), isTrue);
    await lists.setChosen(entry, ['pl1'], false);
    expect(lists.itemsOf(entry, 'pl1'), isEmpty);
    expect([for (final c in lists.chosen) c.playlist.id], ['pl2']);

    // Kept for next time.
    final again = JellyfinPlaylists(storage: storage, servers: servers, host: jf);
    await again.load();
    expect(again.isChosen(entry, 'pl2'), isTrue);
    expect(again.isChosen(entry, 'pl1'), isFalse);
    expect(again.itemsOf(entry, 'pl2'), hasLength(2));
    again.dispose();
  });

  test('a playlist made later is New, not ticked, until Playlists… is closed', () async {
    await start();
    await jf.sync(entry);
    server.lists['pl3'] = (name: 'Kids', type: 'Video', public: true, items: [{'Id': 'v9', 'Type': 'Video', 'Name': 'Clip'}]);
    await jf.sync(entry);
    expect(lists.isNew(entry, 'pl3'), isTrue);
    expect(lists.isNew(entry, 'pl1'), isFalse);
    expect(lists.isChosen(entry, 'pl3'), isFalse);
    expect(lists.chosen, isEmpty);
    expect(lists.statusFor(entry), contains('1 new'));
    await lists.markSeen(entry);
    expect(lists.newCount(entry), 0);
  });

  test('a playlist deleted or made private on the server loses its tick; the new list is read each sync', () async {
    await start();
    await jf.sync(entry);
    await lists.setChosen(entry, ['pl1', 'pl2'], true);
    server.lists.remove('pl2');
    server.lists['pl1']!.items.add({'Id': 's3', 'Type': 'Audio', 'Name': 'Songbird'});
    await jf.sync(entry);
    expect([for (final c in lists.chosen) c.playlist.id], ['pl1']);
    expect([for (final i in lists.itemsOf(entry, 'pl1')) i.id], ['s2', 's1', 's3']);
    expect(lists.isChosen(entry, 'pl2'), isFalse);
  });

  test('each profile keeps its own ticks', () async {
    await start();
    await jf.sync(entry);
    await lists.setChosen(entry, ['pl1'], true);
    final other = Storage.at(Directory(p.join(dir.path, 'other'))..createSync());
    await lists.useStorage(other);
    expect(lists.chosen, isEmpty);
    await lists.useStorage(storage);
    expect(lists.isChosen(entry, 'pl1'), isTrue);
  });

  test('removing the server forgets its playlists', () async {
    await start();
    await jf.sync(entry);
    await lists.setChosen(entry, ['pl1'], true);
    await lists.forget(entry.id);
    expect(lists.playlistsOf(entry), isEmpty);
    expect(lists.chosen, isEmpty);
  });

  testWidgets('Playlists… filters by kind, New and Ticked, and ticks from the list', (tester) async {
    await tester.runAsync(() async {
      await start();
      await jf.sync(entry);
    });
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ServerPlaylistsDialog(model: lists, server: entry))));
    await tester.pump();
    expect(find.text('Road trip'), findsOneWidget);
    expect(find.text('Workouts'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playlist-kind-videos')));
    await tester.pump();
    expect(find.text('Road trip'), findsNothing);
    expect(find.text('Workouts'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('playlist-kind-videos')));
    await tester.pump();

    await tester.runAsync(() => lists.setChosen(entry, ['pl1'], true));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('playlist-ticked')));
    await tester.pump();
    expect(find.text('Road trip'), findsOneWidget);
    expect(find.text('Workouts'), findsNothing);
    expect(find.text('Ticked (1)'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('playlist-search')), 'zzz');
    await tester.pump();
    expect(find.text('No playlists match.'), findsOneWidget);
  });

  group('Libraries… (Part 8: filters from the media libraries)', () {
    Future<void> withVideos() async {
      await start(uses: {MediaKind.music, MediaKind.videos});
      server.views.add({'Id': 'films', 'Name': 'Movies', 'CollectionType': 'movies'});
    }

    bool hasVideo(String item) => videos.serverVideosOf(entry.id).any((v) => v.id == 'jf:${entry.id}:$item');

    test('the first read keeps every library as it was: none New, all read', () async {
      await withVideos();
      await jf.sync(entry);
      expect(jf.isLibraryNew(entry, 'films'), isFalse);
      expect(music.isLibraryNew(entry, 'music'), isFalse);
      expect(jf.isLibraryShown(entry, 'films'), isTrue);
      expect(hasVideo('f1'), isTrue);
    });

    test('a library made later waits, marked New, until it is ticked; a music-videos one has its own type', () async {
      await withVideos();
      await jf.sync(entry);
      server.views.add({'Id': 'mv', 'Name': 'Music Videos', 'CollectionType': 'musicvideos'});
      await jf.sync(entry);
      expect(jf.isLibraryNew(entry, 'mv'), isTrue);
      expect(jf.isLibraryShown(entry, 'mv'), isFalse);
      expect(hasVideo('m1'), isFalse);
      // Still left out after another read.
      await jf.sync(entry);
      expect(hasVideo('m1'), isFalse);

      await jf.setLibrariesShown(entry, ['mv'], true);
      expect(jf.isLibraryNew(entry, 'mv'), isFalse);
      expect(hasVideo('m1'), isTrue);
      final clip = videos.serverVideosOf(entry.id).firstWhere((v) => v.id == 'jf:${entry.id}:m1');
      expect(clip.category, 'Music Videos');
      // It stays ticked.
      await jf.sync(entry);
      expect(hasVideo('m1'), isTrue);
    });

    test('closing Libraries… clears New, but the library stays left out until ticked', () async {
      await withVideos();
      await jf.sync(entry);
      server.views.add({'Id': 'mv', 'Name': 'Music Videos', 'CollectionType': 'musicvideos'});
      await jf.sync(entry);
      await jf.markLibrariesSeen(entry);
      expect(jf.isLibraryNew(entry, 'mv'), isFalse);
      await jf.sync(entry);
      expect(jf.isLibraryShown(entry, 'mv'), isFalse);
      expect(hasVideo('m1'), isFalse);
    });

    test('ticking several at once reads the server once', () async {
      await withVideos();
      await jf.sync(entry);
      server.views.add({'Id': 'mv', 'Name': 'Music Videos', 'CollectionType': 'musicvideos'});
      server.views.add({'Id': 'home', 'Name': 'Home videos', 'CollectionType': 'homevideos'});
      await jf.sync(entry);
      final before = server.requests.where((r) => r.url.path == '/UserViews').length;
      await jf.setLibrariesShown(entry, ['mv', 'home', 'films'], false);
      await jf.setLibrariesShown(entry, ['mv', 'home'], true);
      expect(server.requests.where((r) => r.url.path == '/UserViews').length - before, 2);
      expect(hasVideo('f1'), isFalse);
      expect(hasVideo('m1'), isTrue);
    });

    testWidgets('lists music and video libraries together, with a chip per kind', (tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await withVideos();
        server.views.add({'Id': 'mv', 'Name': 'Music Videos', 'CollectionType': 'musicvideos'});
        await jf.sync(entry);
      });
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: JellyfinLibrariesDialog(server: entry, videos: jf, music: music))));
      await tester.pump();
      expect([for (final v in jf.librariesOf(entry)) v.name], ['Movies', 'Music Videos']);
      expect(find.text('Music'), findsWidgets);
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('Music Videos'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('library-kind-Films')));
      await tester.pump();
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('Music Videos'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('library-kind-Films')));
      await tester.pump();
      await tester.enterText(find.byKey(const ValueKey('library-search')), 'zzz');
      await tester.pump();
      expect(find.text('No libraries match.'), findsOneWidget);
    });
  });
}

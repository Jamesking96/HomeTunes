// Part 5 step 1 (12 Dec 2026): music from a Jellyfin server. A pretend Jellyfin (http's
// MockClient) with a music library: its songs come into the library as `jfm:` tracks with their
// details, covers are downloaded, the player opens them with the sign-in in a header (never in the
// address), songs the music server has too are shown once (and what pointed at the music
// server's copy follows), and switching the server off for music takes them away.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/track_matching.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/remote_music.dart';
import 'package:hometunes/state/server_music.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'fake_audio_engine.dart';

Map<String, dynamic> song(String id, String name, int n, {String album = 'Rumours', int seconds = 200}) => {
      'Id': id,
      'Type': 'Audio',
      'Name': name,
      'Album': album,
      'AlbumId': 'alb1',
      'AlbumPrimaryImageTag': 'tagA',
      'AlbumArtist': 'Fleetwood Mac',
      'Artists': ['Fleetwood Mac'],
      'IndexNumber': n,
      'ParentIndexNumber': 1,
      'ProductionYear': 1977,
      'Genres': ['Rock'],
      'RunTimeTicks': seconds * 10000000,
      'MediaSources': [
        {'Container': 'flac'}
      ],
    };

class FakeServer {
  final requests = <http.Request>[];
  late final client = MockClient((r) async {
    requests.add(r);
    final path = r.url.path;
    http.Response json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
    if (path == '/Users/AuthenticateByName') {
      return json({'AccessToken': 'tok1', 'User': {'Id': 'user1'}, 'ServerId': 'srv'});
    }
    if (!(r.headers['Authorization'] ?? '').contains('tok1')) return http.Response('', 401);
    if (path == '/UserViews') {
      return json({
        'Items': [
          {'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'},
        ]
      });
    }
    if (path == '/Items') {
      final types = r.url.queryParameters['includeItemTypes'] ?? '';
      final items = types == 'Audio' && r.url.queryParameters['parentId'] == 'music'
          ? [song('s1', 'Dreams', 2), song('s2', 'Go Your Own Way', 5)]
          : <Map<String, dynamic>>[];
      return json({'Items': items, 'TotalRecordCount': items.length});
    }
    if (path.startsWith('/Items/') && path.contains('/Images/')) {
      return http.Response.bytes([0xFF, 0xD8, 0xFF, 1, 2], 200, headers: {'content-type': 'image/jpeg'});
    }
    return http.Response('', 404);
  });
}

void main() {
  late Directory dir;
  late Storage storage;
  late LibraryModel lib;
  late ServersModel servers;
  late ServerVideosModel jf;
  late JellyfinMusic music;
  late ServerEntry entry;
  late FakeServer server;

  Future<void> start({List<Track> musicServer = const []}) async {
    dir = Directory.systemTemp.createTempSync('hometunes_jf_music');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    if (musicServer.isNotEmpty) {
      await storage.write('library.json', {'local': [], 'remote': [for (final t in musicServer) t.toJson()]});
    }
    final secrets = MemorySecretStore();
    lib = LibraryModel(storage, secrets: secrets);
    await lib.load();
    servers = ServersModel(storage, lib);
    final videos = VideoLibraryModel(storage, lib);
    server = FakeServer();
    entry = await servers.add(
      type: ServerType.jellyfin,
      name: 'Den',
      url: 'http://10.0.0.5:8096',
      username: 'james',
      password: 'sesame',
      uses: {MediaKind.music},
    );
    jf = ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets, httpClient: () => server.client);
    music = JellyfinMusic(storage: storage, library: lib, servers: servers, host: jf, artDir: storage.artDir);
    jf.music = music;
    await jf.load();
    await music.load();
  }

  tearDown(() async {
    music.dispose();
    jf.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ok(), isTrue);
  }

  test('a sync brings the music library in, with details and the album cover', () async {
    await start();
    await jf.sync(entry);
    final dreams = lib.byId(remoteMusicId(entry.id, 's1'))!;
    expect(dreams.title, 'Dreams');
    expect(dreams.artist, 'Fleetwood Mac');
    expect(dreams.album, 'Rumours');
    expect(dreams.trackNumber, 2);
    expect(dreams.year, 1977);
    expect(dreams.duration, const Duration(seconds: 200));
    expect(lib.albums.where((a) => a.title == 'Rumours'), hasLength(1));
    await until(() => lib.byId(remoteMusicId(entry.id, 's1'))?.art != null);
    expect(File(lib.byId(remoteMusicId(entry.id, 's1'))!.art!).existsSync(), isTrue);
    expect(music.statusFor(servers.byId(entry.id)!), contains('2 songs'));
    // Kept for next time.
    final again = JellyfinMusic(storage: storage, library: LibraryModel(storage), servers: servers, host: jf, artDir: storage.artDir);
    await again.load();
    expect(again.countOf(entry), 2);
    again.dispose();
  });

  test('playing: the sign-in goes in a header, never in the address', () async {
    await start();
    await jf.sync(entry);
    final engine = FakeAudioEngine();
    final player = PlayerModel(lib, engine: engine);
    await player.playTracks([lib.byId(remoteMusicId(entry.id, 's1'))!]);
    final m = engine.items.first;
    expect(m.uri, contains('/Audio/s1/stream.flac'));
    expect(m.uri, isNot(contains('tok1')));
    expect(m.headers?['Authorization'], contains('tok1'));
    player.dispose();
  });

  test('songs the music server has too are shown once, from Jellyfin, with its copy as a fallback', () async {
    Track sub(String id, String title, int n) => Track(
        id: 'server:$id',
        source: TrackSource.server,
        title: title,
        artist: 'Fleetwood Mac',
        album: 'Rumours',
        albumArtist: 'Fleetwood Mac',
        trackNumber: n,
        duration: const Duration(seconds: 201),
        remoteId: id);
    final pairs = matchDuplicateSongs([sub('a', 'Dreams', 2), sub('b', 'Songbird', 9)], [
      Track(
          id: 'jfm:x:s1',
          source: TrackSource.server,
          title: 'Dreams',
          artist: 'Fleetwood Mac',
          album: 'Rumours',
          albumArtist: 'Fleetwood Mac',
          trackNumber: 2,
          duration: const Duration(seconds: 200)),
    ]);
    expect(pairs, {'server:a': 'jfm:x:s1'});

    await start(musicServer: [sub('a', 'Dreams', 2), sub('b', 'Songbird', 9)]);
    await jf.sync(entry);
    final jfm = remoteMusicId(entry.id, 's1');
    expect(lib.fallbackFor(jfm)?.id, 'server:a');
    expect(lib.tracks.where((t) => t.title == 'Dreams'), hasLength(1));
    expect(lib.tracks.firstWhere((t) => t.title == 'Dreams').id, jfm);
  });

  test('switched off for music: the songs leave the library', () async {
    await start();
    await jf.sync(entry);
    expect(lib.tracks, hasLength(2));
    await servers.update(servers.byId(entry.id)!.copyWith(uses: {MediaKind.videos}));
    await until(() => lib.tracks.isEmpty);
  });
}

// 0.2.1: videos from a Jellyfin server. A pretend server (http's MockClient) answers like the
// user's Jellyfin 12.3 does: signing in, libraries, series and episodes and films with their
// places, pictures, and the playing reports. Checks the client, ServerVideosModel (the Videos tab
// gets the server's videos, places both ways, nothing secret saved in files), the video page
// playing from it, and Test connection signing in.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/engine/engines.dart' show VideoBuffer;
import 'package:hometunes/services/jellyfin_client.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/server_probe.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/filters.dart' show searchText, titleMatches;
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/remote_videos.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/state/video_session.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'fake_audio_engine.dart';
import 'fake_video_engine.dart';

/// A pretend Jellyfin server.
class FakeJellyfin {
  final String password;
  FakeJellyfin({this.password = 'sesame'});

  /// Tokens it has handed out and still accepts.
  final Set<String> tokens = {};
  int signIns = 0;

  /// Every request: "METHOD /path?query", and the bodies of the POSTs.
  final List<String> requests = [];
  final List<Map<String, dynamic>> bodies = [];

  /// Whether it answers at all.
  bool up = true;

  /// Its backgrounds for whatever is asked about, and whether the user may change them.
  List<({String name, String tag, int size})> backdrops = [(name: 'A', tag: 'a', size: 50), (name: 'B', tag: 'b', size: 60)];
  bool admin = true, swaps = true;
  int tagNo = 0;

  /// The user's places on the server, by item id.
  final Map<String, Map<String, dynamic>> userData = {
    'ep2': {'PlaybackPositionTicks': 6000000000, 'Played': false, 'LastPlayedDate': '2026-10-20T20:00:00.0000000Z'},
    'film1': {'PlaybackPositionTicks': 0, 'Played': true, 'LastPlayedDate': '2026-10-01T20:00:00Z'},
  };

  Map<String, dynamic> episode(String id, int season, int ep, String name, {String? seasonName}) => {
        'Id': id,
        'Type': 'Episode',
        'Name': name,
        'SeriesName': 'Silo',
        'SeriesId': 'silo',
        'SeasonName': seasonName ?? 'Season $season',
        'SeasonId': 'silo-s$season',
        'ParentIndexNumber': season,
        'IndexNumber': ep,
        'RunTimeTicks': 30000000000, // 50 minutes
        'Overview': 'Episode $ep.',
        'Genres': ['Drama'],
        'DateCreated': '2026-10-24T10:00:00.0000000Z',
        'Width': 1920,
        'Height': 1080,
        'ImageTags': {'Primary': 'tag$id'},
        'SeriesPrimaryImageTag': 'silotag',
        'MediaSources': [
          {
            'Container': 'mkv',
            'Size': 1500000000,
            'MediaStreams': [
              {'Type': 'Subtitle', 'Index': 3, 'Codec': 'subrip', 'IsExternal': true, 'DisplayTitle': 'English', 'Language': 'eng'},
              {'Type': 'Subtitle', 'Index': 4, 'Codec': 'PGSSUB', 'IsExternal': true, 'DisplayTitle': 'Pictures'},
            ],
          }
        ],
        'UserData': userData[id] ?? {'PlaybackPositionTicks': 0, 'Played': false},
      };

  List<Map<String, dynamic>> get episodes => [
        episode('ep1', 1, 1, 'Freedom Day'),
        episode('ep2', 1, 2, 'Holston\'s Pick'),
        episode('ep3', 2, 1, 'The Engineer', seasonName: 'Outside'),
      ];

  List<Map<String, dynamic>> get films => [
        {
          'Id': 'film1',
          'Type': 'Movie',
          'Name': 'Dune',
          'ProductionYear': 2021,
          'RunTimeTicks': 93600000000,
          'Container': 'mp4',
          'ImageTags': {'Primary': 'p1', 'Thumb': 't1'},
          'MediaSources': [
            {'Container': 'mp4', 'Size': 4000000000},
          ],
          'UserData': userData['film1'],
        },
      ];

  bool authorised(http.Request r) {
    final auth = r.headers['Authorization'] ?? '';
    final m = RegExp(r'Token="([^"]+)"').firstMatch(auth);
    return m != null && tokens.contains(m.group(1));
  }

  http.Response json(Object body, [int status = 200]) =>
      http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

  late final MockClient client = MockClient((r) async {
    requests.add('${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}');
    if (r.body.isNotEmpty) {
      try {
        bodies.add(Map<String, dynamic>.from(jsonDecode(r.body) as Map));
      } catch (_) {}
    }
    if (!up) throw const SocketException('connection refused');
    final path = r.url.path;
    if (path == '/System/Info/Public') {
      return json({'ServerName': 'DESKTOP', 'Version': '12.3.0', 'ProductName': 'Jellyfin Server', 'Id': 'srv'});
    }
    if (path == '/Users/AuthenticateByName') {
      final b = jsonDecode(r.body) as Map;
      if (b['Username'] != 'james' || b['Pw'] != password) return http.Response('', 401);
      signIns++;
      final t = 'token${tokens.length + 1}';
      tokens.add(t);
      return json({'AccessToken': t, 'User': {'Id': 'user1'}, 'ServerId': 'srv'});
    }
    if (!authorised(r)) return http.Response('', 401);
    if (path == '/Sessions/Logout') {
      tokens.removeWhere((t) => (r.headers['Authorization'] ?? '').contains(t));
      return http.Response('', 204);
    }
    if (path == '/UserViews') {
      return json({
        'Items': [
          {'Id': 'tv', 'Name': 'TV Shows', 'CollectionType': 'tvshows'},
          {'Id': 'films', 'Name': 'Films', 'CollectionType': 'movies'},
          {'Id': 'music', 'Name': 'Music', 'CollectionType': 'music'},
        ],
      });
    }
    if (path == '/Items') {
      final q = r.url.queryParameters;
      final types = q['includeItemTypes'] ?? '';
      List<Map<String, dynamic>> all;
      if (types.startsWith('Series')) {
        all = q['parentId'] == 'tv'
            ? [
                {
                  'Id': 'silo',
                  'Name': 'Silo',
                  'Overview': 'People live underground.',
                  'Genres': ['Sci-Fi'],
                  'ProductionYear': 2023,
                  // Ratings and the cast (Part 7).
                  'CommunityRating': 8.1,
                  'People': [
                    {'Name': 'Rebecca Ferguson', 'Role': 'Juliette', 'Type': 'Actor', 'Id': 'rf', 'PrimaryImageTag': 'rftag'},
                  ],
                },
                // Season 1 has its own poster; season 2 has none (10 Dec 2026, media redesign Part 6).
                if (types.contains('Season')) ...[
                  {'Id': 'silo-s1', 'Type': 'Season', 'Name': 'Season 1', 'ImageTags': {'Primary': 's1tag'}},
                  {'Id': 'silo-s2', 'Type': 'Season', 'Name': 'Outside'},
                ],
              ]
            : [];
      } else {
        all = switch (q['parentId']) { 'tv' => episodes, 'films' => films, _ => [] };
      }
      final start = int.parse(q['startIndex'] ?? '0'), limit = int.parse(q['limit'] ?? '100');
      final page = all.skip(start).take(limit).toList();
      return json({'Items': page, 'TotalRecordCount': all.length});
    }
    if (r.method == 'GET' && RegExp(r'^/Items/(ep\d|film1)$').hasMatch(path)) {
      final id = path.split('/').last;
      return json([...episodes, ...films].firstWhere((x) => x['Id'] == id));
    }
    // Backgrounds: [name, size] in order; a swap gives both new tags, as Jellyfin's do.
    if (RegExp(r'^/Items/\w+/Images$').hasMatch(path)) {
      return json([
        {'ImageType': 'Primary', 'ImageTag': 'x', 'Size': 9},
        for (final (i, b) in backdrops.indexed) {'ImageType': 'Backdrop', 'ImageIndex': i, 'ImageTag': b.tag, 'Size': b.size},
      ]);
    }
    if (r.method != 'GET' && path.contains('/Images/Backdrop')) {
      if (!admin) return http.Response('', 403);
      final parts = path.split('/');
      if (r.method == 'DELETE') {
        backdrops.removeAt(int.parse(parts.last));
      } else if (parts.last == 'Index') {
        if (swaps) {
          final i = int.parse(parts[5]), j = int.parse(r.url.queryParameters['newIndex']!);
          final a = backdrops[i], b = backdrops[j];
          backdrops[i] = (name: b.name, tag: 't${++tagNo}', size: b.size);
          backdrops[j] = (name: a.name, tag: 't${++tagNo}', size: a.size);
        }
      } else {
        expect(r.headers['Content-Type'], startsWith('image/jpeg'));
        final bytes = base64Decode(r.body);
        backdrops.add((name: 'sent${bytes.length}', tag: 't${++tagNo}', size: bytes.length));
      }
      return http.Response('', 204);
    }
    if (path.startsWith('/Items/') && path.contains('/Images/')) {
      return http.Response.bytes([0xFF, 0xD8, 0xFF, 1, 2, 3], 200, headers: {'content-type': 'image/jpeg'});
    }
    if (path.startsWith('/Sessions/Playing') || path.startsWith('/UserPlayedItems/') || path.startsWith('/UserItems/')) {
      return http.Response('', 204);
    }
    return http.Response('', 404);
  });
}

void main() {
  late Directory dir;
  late Storage storage;
  late MemorySecretStore secrets;
  late LibraryModel lib;
  late ServersModel servers;
  late VideoLibraryModel videos;
  late FakeJellyfin server;
  late ServerVideosModel model;
  late ServerEntry entry;

  Future<ServerVideosModel> makeModel() async {
    final m = ServerVideosModel(
      storage: storage,
      servers: servers,
      videos: videos,
      secrets: secrets,
      appVersion: '0.2.1',
      httpClient: () => server.client,
      deviceName: 'Test PC',
    );
    await m.load();
    return m;
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('hometunes_jellyfin');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    secrets = MemorySecretStore();
    lib = LibraryModel(storage, secrets: secrets);
    servers = ServersModel(storage, lib);
    videos = VideoLibraryModel(storage, lib);
    server = FakeJellyfin();
    entry = await servers.add(
      type: ServerType.jellyfin,
      name: 'Den',
      url: 'http://192.168.0.10:8096',
      username: 'james',
      password: 'sesame',
      uses: {MediaKind.videos},
    );
    model = await makeModel();
  });

  tearDown(() async {
    model.dispose();
    await videos.settle();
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

  /// [until] for a check that reads a file.
  Future<void> untilRead(Future<bool> Function() ok) async {
    for (var i = 0; i < 400 && !await ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await ok(), isTrue);
  }

  test('a big answer from the server (a page of videos) is read in the background, the same (0.2.12)', () async {
    final page = {
      'Items': [
        for (var i = 0; i < 400; i++)
          {'Id': 'v$i', 'Type': 'Movie', 'Name': 'Film number $i — “quoted”', 'Overview': 'x' * 200},
      ],
      'TotalRecordCount': 400,
    };
    final body = utf8.encode(jsonEncode(page));
    expect(body.length, greaterThan(JellyfinClient.bigAnswer));
    final client = MockClient((req) async => http.Response.bytes(body, 200, headers: {'content-type': 'application/json'}));
    final c = JellyfinClient(baseUrl: 'http://192.168.0.10:8096', deviceId: 'dev1', token: 't', userId: 'u', httpClient: client);
    final items = await c.items(parentId: 'films', types: const ['Movie'], pageSize: 400);
    expect(items, hasLength(400));
    expect(items[7]['Name'], 'Film number 7 — “quoted”');
  });

  group('the client', () {
    test('signs in with the password once, then sends only the token, never in an address', () async {
      final c = JellyfinClient(baseUrl: 'http://192.168.0.10:8096/', deviceId: 'dev1', httpClient: server.client);
      final r = await c.signIn('james', 'sesame');
      expect(r.token, 'token1');
      expect(r.userId, 'user1');
      expect(c.authorization, contains('Token="token1"'));
      expect(c.authorization, contains('DeviceId="dev1"'));
      final views = await c.views();
      expect(views.map((v) => v.name), ['TV Shows', 'Films', 'Music']);
      expect(views.where((v) => v.holdsVideos).map((v) => v.id), ['tv', 'films']);
      // Addresses for the player, downloads and pictures carry no token.
      for (final u in [c.streamUri('ep1', container: 'mkv'), c.convertedUri('ep1', maxHeight: 720), c.downloadUri('ep1'),
          c.imageUri('ep1', 'Primary')]) {
        expect(u.toString(), isNot(contains('token1')));
        expect(u.toString(), isNot(contains('api_key')));
      }
      expect(c.mediaHeaders['Authorization'], contains('token1'));
      expect(server.requests.every((r) => !r.contains('token1') && !r.contains('sesame')), isTrue);
    });

    test('a wrong password says so', () async {
      final c = JellyfinClient(baseUrl: 'http://192.168.0.10:8096', deviceId: 'd', httpClient: server.client);
      await expectLater(
        c.signIn('james', 'nope'),
        throwsA(isA<JellyfinException>().having((e) => e.message, 'message', contains('user name or password'))),
      );
    });

    test('long lists are read a page at a time', () async {
      final c = JellyfinClient(baseUrl: 'http://192.168.0.10:8096', deviceId: 'd', httpClient: server.client);
      await c.signIn('james', 'sesame');
      final pages = <(int, int)>[];
      final items = await c.items(parentId: 'tv', types: const ['Episode'], pageSize: 2, onProgress: (d, t) => pages.add((d, t)));
      expect(items.map((x) => x['Id']), ['ep1', 'ep2', 'ep3']);
      expect(pages, [(2, 3), (3, 3)]);
    });

    test('converted copies carry on from a place, keeping the original\'s clock', () {
      final c = JellyfinClient(baseUrl: 'http://x:8096', deviceId: 'd');
      final u = c.convertedUri('ep1', maxHeight: 720, start: const Duration(minutes: 10));
      expect(u.path, '/Videos/ep1/stream.mkv');
      expect(u.queryParameters['startTimeTicks'], '${const Duration(minutes: 10).inMicroseconds * 10}');
      expect(u.queryParameters['copyTimestamps'], 'true');
      expect(u.queryParameters['videoBitRate'], '4000000');
      expect(u.queryParameters['static'], 'false');
      c.close();
    });
  });

  group('a background for the server too', () {
    List<String> names() => [for (final b in server.backdrops) b.name];
    VideoCollection of(String name) => videos.collections.firstWhere((c) => c.name == name);

    test('goes first, on the series for a show; the server\'s own stay; sent again replaces only ours', () async {
      await model.sync(entry);
      expect(model.backgroundServerOf(of('Silo'))?.name, 'Den');
      expect(await model.sendBackground(of('Silo'), List.filled(10, 1)), isNull);
      expect(names(), ['sent10', 'B', 'A']);
      expect(server.requests, contains('POST /Items/silo/Images/Backdrop'));
      expect(await model.sendBackground(of('Silo'), List.filled(11, 1)), isNull);
      expect(names(), ['sent11', 'B', 'A']);
      // Remembered after a restart, then taken off again: as it was.
      await model.sync(entry);
      model.dispose();
      model = await makeModel();
      expect(await model.takeBackBackground(of('Silo')), isNull);
      expect(names(), ['A', 'B']);
      expect(await model.takeBackBackground(of('Silo')), isNull);
      expect(names(), ['A', 'B']);
    });

    test('a film with none, or one, of its own', () async {
      await model.sync(entry);
      for (final own in [<({String name, String tag, int size})>[], [(name: 'A', tag: 'a', size: 50)]]) {
        server.backdrops = [...own];
        expect(await model.sendBackground(of('Dune'), List.filled(10, 1)), isNull);
        expect(names(), ['sent10', for (final o in own) o.name]);
        expect(server.requests, contains('POST /Items/film1/Images/Backdrop'));
        expect(await model.takeBackBackground(of('Dune')), isNull);
        expect(names(), [for (final o in own) o.name]);
      }
    });

    test('refused or not possible: says why and leaves the server as it was', () async {
      await model.sync(entry);
      server.admin = false;
      expect(await model.sendBackground(of('Dune'), List.filled(10, 1)), contains('administrator'));
      server
        ..admin = true
        ..swaps = false;
      expect(await model.sendBackground(of('Dune'), List.filled(10, 1)), contains('first'));
      expect(names(), ['A', 'B']);
      // Changed in Jellyfin since: someone else's picture is never taken off.
      server.swaps = true;
      expect(await model.sendBackground(of('Dune'), List.filled(10, 1)), isNull);
      server.backdrops = [(name: 'C', tag: 'c', size: 70)];
      expect(await model.takeBackBackground(of('Dune')), isNull);
      expect(names(), ['C']);
      server.up = false;
      expect(await model.sendBackground(of('Dune'), List.filled(10, 1)), isNotNull);
    });
  });

  group('the Videos tab', () {
    test('a sync brings the server\'s series and films in as collections, with seasons and places', () async {
      await model.sync(entry);
      final ids = videos.videos.map((v) => v.id).toSet();
      expect(ids, {'jf:${entry.id}:ep1', 'jf:${entry.id}:ep2', 'jf:${entry.id}:ep3', 'jf:${entry.id}:film1'});
      // The music library isn't read for videos.
      expect(server.requests.any((r) => r.contains('parentId=music')), isFalse);

      final silo = videos.collectionNamed('Silo')!;
      expect(silo.category, 'TV');
      expect(silo.description, 'People live underground.');
      expect(silo.videos.map((v) => v.episodeLabel), ['S1 E1', 'S1 E2', 'S2 E1']);
      expect(videos.groupLabel(silo, 'Season 2', [silo.videos[2]]), 'Season 2 – Outside');
      final ep1 = videos.byId('jf:${entry.id}:ep1')!;
      expect(ep1.format, 'MKV');
      expect(ep1.duration, const Duration(minutes: 50));
      expect(ep1.resolution, '1920×1080');
      expect(ep1.genre, 'Drama');
      // The subtitle file it keeps beside it (a picture subtitle can't be fetched on its own, but
      // since 14 Nov 2026 it's listed too: the TVs ask the server to draw it in).
      expect(serverSubtitleFiles(ep1).length, 1);
      expect(serverSubtitle(serverSubtitleFiles(ep1).single)!.format, 'srt');
      expect(ep1.subtitles.length, 2);

      final dune = videos.collectionNamed('Dune')!;
      expect(dune.category, 'Films');
      expect(dune.year, 2021);

      // Where you got to on the server.
      expect(videos.placeOf('jf:${entry.id}:ep2')!.position, const Duration(minutes: 10));
      expect(videos.placeOf('jf:${entry.id}:film1')!.watched, isTrue);
      expect(videos.continueWatching.map((v) => v.id), ['jf:${entry.id}:ep2']);
      expect(videos.serverNameOf(ep1), 'Den');
      expect(model.statusFor(entry), contains('4 videos'));
      expect(model.okFor(entry), isTrue);
    });

    test('pictures are downloaded, and the collection gets the series\' poster', () async {
      await model.sync(entry);
      await until(() => videos.byId('jf:${entry.id}:ep1')?.thumb != null);
      final ep1 = videos.byId('jf:${entry.id}:ep1')!;
      expect(File(ep1.thumb!).existsSync(), isTrue);
      expect(p.isWithin(storage.artDir, ep1.thumb!), isTrue);
      expect(videos.thumbFile(ep1), ep1.thumb);
      await until(() => videos.coverFile(videos.collectionNamed('Silo')!)?.contains('silo-Primary') ?? false);
      // The season's own poster, where the server has one (media redesign Part 6).
      await until(() => videos.byId('jf:${entry.id}:ep1')?.seasonCover != null);
      expect(videos.byId('jf:${entry.id}:ep1')!.seasonCover, contains('silo-s1-Primary'));
      expect(File(videos.byId('jf:${entry.id}:ep2')!.seasonCover!).existsSync(), isTrue);
      expect(videos.byId('jf:${entry.id}:ep3')!.seasonCover, isNull);
      expect(server.requests.any((r) => r.contains('/Items/silo-s1/Images/Primary')), isTrue);
      // The show's details, with the cast member's photo downloaded (Part 7).
      final show = videos.collectionInfo(videos.collectionNamed('Silo')!)!;
      expect(show.audience, 8.1);
      expect(show.cast.single.name, 'Rebecca Ferguson');
      await until(() => File(show.cast.single.photo!).existsSync());
      expect(server.requests.where((r) => r.contains('/Items/rf/Images/Primary')).length, 1); // once, not per episode
    });

    test('nothing secret goes in the files: the token is in protected storage', () async {
      await model.sync(entry);
      final saved = jsonEncode(await storage.read(ServerVideosModel.fileName));
      expect(saved, isNot(contains('token1')));
      expect(saved, isNot(contains('sesame')));
      expect(await secrets.read(ServerVideosModel.tokenKey(entry)), 'token1');
      final videosFile = jsonEncode(await storage.read(VideoLibraryModel.fileName));
      expect(videosFile, isNot(contains('token1')));
    });

    test('what was read shows straight away next time, before the server answers', () async {
      await model.sync(entry);
      await videos.settle();
      model.dispose();
      final videos2 = VideoLibraryModel(storage, lib);
      await videos2.load();
      final again = ServerVideosModel(storage: storage, servers: servers, videos: videos2, secrets: secrets,
          httpClient: () => server.client);
      server.up = false;
      await again.load();
      expect(videos2.collectionNamed('Silo')!.videos.length, 3);
      expect(videos2.placeOf('jf:${entry.id}:ep2')!.position, const Duration(minutes: 10));
      // The server is off: the card says so.
      await again.sync(entry);
      expect(again.okFor(entry), isFalse);
      expect(again.statusFor(entry), contains('Couldn\'t read it'));
      expect(videos2.collectionNamed('Silo')!.videos.length, 3); // still shown
      again.dispose();
      await videos2.settle();
      model = await makeModel(); // for tearDown
    });

    test('the saved token is used, and when the server stops taking it HomeTunes signs in again', () async {
      await model.sync(entry);
      expect(server.signIns, 1);
      await model.sync(entry);
      expect(server.signIns, 1); // the token was kept
      server.tokens.clear(); // signed out on the server
      await model.sync(entry);
      expect(server.signIns, 2);
      expect(model.okFor(entry), isTrue);
    });

    test('a scan of the video folders leaves server videos and their places alone', () async {
      await model.sync(entry);
      final folder = Directory(p.join(dir.path, 'vids'))..createSync();
      File(p.join(folder.path, 'Home.mkv')).writeAsBytesSync([1]);
      await lib.addVideoFolder(folder.path);
      await videos.scan();
      expect(videos.videos.length, 5);
      expect(videos.placeOf('jf:${entry.id}:ep2'), isNotNull);
    });

    test('switching the server off for videos takes them away; removing it forgets them', () async {
      await model.sync(entry);
      await servers.setUse(servers.byId(entry.id)!, MediaKind.videos, false);
      expect(videos.videos, isEmpty);
      expect(videos.placeOf('jf:${entry.id}:ep2'), isNotNull); // kept for switching back
      await servers.setUse(servers.byId(entry.id)!, MediaKind.videos, true);
      await until(() => videos.videos.length == 4);
      await servers.remove(servers.byId(entry.id)!);
      await until(() => videos.videos.isEmpty && videos.placeOf('jf:${entry.id}:ep2') == null);
      await until(() => secrets.values.isEmpty);
    });

    test('a library can be left out', () async {
      await model.sync(entry);
      expect(model.librariesOf(entry).map((v) => v.name), ['TV Shows', 'Films']);
      await model.setLibraryShown(entry, 'films', false);
      expect(videos.collectionNamed('Dune'), isNull);
      expect(videos.collectionNamed('Silo'), isNotNull);
      expect(model.statusFor(entry), contains('1 library left out'));
    });

    test('a newer place here wins over the server\'s, and is sent to it', () async {
      await model.sync(entry);
      final id = 'jf:${entry.id}:ep2';
      server.up = false;
      videos.savePlace(id, const Duration(minutes: 30), const Duration(minutes: 50));
      // Stopping while the server is off: kept to send later.
      model.stopped(videos.byId(id)!, const Duration(minutes: 30), const Duration(minutes: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      server.up = true;
      server.requests.clear();
      await model.sync(entry);
      expect(server.requests.any((r) => r.startsWith('POST /UserItems/ep2/UserData')), isTrue);
      final sent = server.bodies.lastWhere((b) => b.containsKey('PlaybackPositionTicks'));
      expect(sent['PlaybackPositionTicks'], const Duration(minutes: 30).inMicroseconds * 10);
      // The server's older place didn't overwrite this one.
      expect(videos.placeOf(id)!.position, const Duration(minutes: 30));
    });

    test('a place that can\'t be sent waits in its own small file, not the catalogue (0.2.12)', () async {
      await model.sync(entry);
      await Future<void>.delayed(const Duration(milliseconds: 300)); // the sync's own saves
      final catalogue = File(p.join(storage.root.path, ServerVideosModel.fileName));
      final before = catalogue.lastModifiedSync();
      await Future<void>.delayed(const Duration(milliseconds: 1100)); // file times are to the second
      server.up = false;
      final id = 'jf:${entry.id}:ep2';
      model.stopped(videos.byId(id)!, const Duration(minutes: 12), const Duration(minutes: 50));
      await untilRead(() async => jsonEncode(await storage.read(ServerVideosModel.pendingFileName)).contains('ep2'));
      expect(catalogue.lastModifiedSync(), before);
      expect(jsonEncode(await storage.read(ServerVideosModel.fileName)), isNot(contains('pending')));
      // Sent at the next sync, and the small file is emptied.
      server.up = true;
      await model.sync(entry);
      expect(server.requests.any((r) => r.startsWith('POST /UserItems/ep2/UserData')), isTrue);
      await untilRead(() async => !jsonEncode(await storage.read(ServerVideosModel.pendingFileName)).contains('ep2'));
    });

    test('places waiting in an older catalogue file move to the small file and are still sent', () async {
      await model.sync(entry);
      await videos.settle();
      await Future<void>.delayed(const Duration(milliseconds: 300)); // the sync's own saves
      // As 0.2.11 left it: the waiting place inside the catalogue.
      final old = await storage.read(ServerVideosModel.fileName) as Map;
      (old['servers'] as Map)[entry.id]['pending'] = {
        'ep1': {'positionMs': 600000, 'watched': false, 'updatedMs': DateTime.now().millisecondsSinceEpoch},
      };
      await storage.write(ServerVideosModel.fileName, old);
      final again = ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets,
          httpClient: () => server.client);
      addTearDown(again.dispose);
      await again.load();
      expect(jsonEncode(await storage.read(ServerVideosModel.pendingFileName)), contains('ep1'));
      expect(jsonEncode(await storage.read(ServerVideosModel.fileName)), isNot(contains('pending')));
      server.requests.clear();
      await again.sync(entry);
      expect(server.requests.any((r) => r.startsWith('POST /UserItems/ep1/UserData')), isTrue);
    });

    test('a re-read that brings nothing new rebuilds nothing and saves nothing (0.2.12)', () async {
      await model.sync(entry);
      await until(() => videos.byId('jf:${entry.id}:ep1')?.thumb != null);
      await videos.settle();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final catalogue = File(p.join(storage.root.path, ServerVideosModel.fileName));
      final before = catalogue.lastModifiedSync();
      await Future<void>.delayed(const Duration(milliseconds: 1100)); // file times are to the second
      var told = 0;
      void count() => told++;
      videos.addListener(count);
      addTearDown(() => videos.removeListener(count));
      final shown = videos.videos;
      await model.sync(entry);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(told, 0);
      expect(identical(videos.videos, shown), isTrue);
      expect(catalogue.lastModifiedSync(), before);
      // Pictures stay on the videos.
      expect(videos.byId('jf:${entry.id}:ep1')?.thumb, isNotNull);
    });

    test('a re-read that finds a newer place brings just that in', () async {
      await model.sync(entry);
      await videos.settle();
      final id = 'jf:${entry.id}:ep1';
      final shown = videos.videos;
      server.userData['ep1'] = {
        'PlaybackPositionTicks': const Duration(minutes: 7).inMicroseconds * 10,
        'Played': false,
        'LastPlayedDate': DateTime.now().add(const Duration(minutes: 1)).toUtc().toIso8601String(),
      };
      await model.sync(entry);
      expect(videos.placeOf(id)?.position, const Duration(minutes: 7));
      expect(identical(videos.videos, shown), isTrue);
    });

    test('signed out here: left alone until Sync now, also after HomeTunes starts again (0.2.30)', () async {
      await model.sync(entry);
      final signIns = server.signIns;
      await model.signOut(entry);
      await model.syncAll(); // the half-hourly read
      model.stopped(videos.byId('jf:${entry.id}:ep2')!, const Duration(minutes: 12), const Duration(minutes: 50));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.signIns, signIns);
      expect(model.statusFor(entry), contains('Signed out'));
      final again = ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets,
          httpClient: () => server.client);
      addTearDown(again.dispose);
      await again.load();
      await again.syncAll();
      expect(server.signIns, signIns);
      await again.sync(entry); // Sync now
      expect(server.signIns, signIns + 1);
      expect(again.okFor(entry), isTrue);
    });

    test('a password turned down is sent once, and not again until asked (0.2.35)', () async {
      await servers.update(entry, password: 'wrong');
      await model.sync(entry);
      int tries() => server.requests.where((r) => r.contains('AuthenticateByName')).length;
      expect(tries(), 1);
      expect(model.okFor(entry), isFalse);
      await model.syncAll(); // the half-hourly read
      await expectLater(model.signedIn(entry), throwsA(isA<JellyfinException>()));
      expect(tries(), 1);
      await servers.update(entry, password: 'sesame');
      await model.sync(entry); // Sync now
      expect(tries(), 2);
      expect(model.okFor(entry), isTrue);
    });

    test('marked not watched on another device: not watched here either (0.2.30)', () async {
      await model.sync(entry);
      final id = 'jf:${entry.id}:film1';
      expect(videos.placeOf(id)?.watched, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      server.userData['film1'] = {'PlaybackPositionTicks': 0, 'Played': false, 'LastPlayedDate': '2026-10-01T20:00:00Z'};
      await model.sync(entry);
      expect(videos.placeOf(id)?.watched ?? false, isFalse);
      // Watched here since the last read, and the server still says not: it stays watched.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await videos.setWatched([id], true);
      await model.sync(entry);
      expect(videos.placeOf(id)?.watched, isTrue);
    });

    test('an older place that couldn\'t be sent doesn\'t replace a newer one on the server (0.2.30)', () async {
      await model.sync(entry);
      final id = 'jf:${entry.id}:ep2';
      server.up = false;
      model.stopped(videos.byId(id)!, const Duration(minutes: 12), const Duration(minutes: 50));
      await untilRead(() async => jsonEncode(await storage.read(ServerVideosModel.pendingFileName)).contains('ep2'));
      // Meanwhile it was watched further on another device.
      server.userData['ep2'] = {
        'PlaybackPositionTicks': const Duration(minutes: 40).inMicroseconds * 10,
        'Played': false,
        'LastPlayedDate': DateTime.now().add(const Duration(minutes: 5)).toUtc().toIso8601String(),
      };
      server
        ..up = true
        ..requests.clear();
      await model.sync(entry);
      expect(server.requests.any((r) => r.startsWith('POST /UserItems/ep2/UserData')), isFalse);
      expect(videos.placeOf(id)?.position, const Duration(minutes: 40));
    });

    test('the half-hourly re-read waits while a video plays', () async {
      var clock = DateTime.now().millisecondsSinceEpoch;
      model.now = () => clock;
      var playing = true;
      model.holdResync = () => playing;
      model.start();
      await until(() => !model.isSyncing(entry));
      server.requests.clear();
      clock += const Duration(minutes: 10).inMilliseconds;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isFalse); // not due yet
      clock += ServerVideosModel.resyncEvery.inMilliseconds;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isFalse); // due, but a video is playing
      playing = false;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isTrue);
      await until(() => !model.isSyncing(entry));
      expect(server.requests, isNotEmpty);
    });

    test('Settings › Servers: how often, reading on opening, and "only Sync now" (0.2.18)', () async {
      var clock = DateTime.now().millisecondsSinceEpoch;
      model.now = () => clock;
      // Not when HomeTunes opens: nothing read at start, then a read once an hour has gone by.
      model.readOnOpen = () => false;
      model.syncEvery = () => const Duration(hours: 1);
      model.start();
      expect(model.isSyncing(entry), isFalse);
      clock += const Duration(minutes: 45).inMilliseconds;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isFalse);
      clock += const Duration(minutes: 16).inMilliseconds;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isTrue);
      await until(() => !model.isSyncing(entry));
      // Only when Sync now is pressed: never by itself.
      model.syncEvery = () => null;
      clock += const Duration(days: 1).inMilliseconds;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isFalse);
    });

    test('Wi-Fi only on mobile data: the opening read waits until it\'s allowed (0.2.18)', () async {
      var allowed = false;
      model.holdResync = () => !allowed;
      model.start();
      expect(model.isSyncing(entry), isFalse);
      allowed = true;
      model.resyncIfDue();
      expect(model.isSyncing(entry), isTrue);
      await until(() => !model.isSyncing(entry));
    });

    test('marking watched tells the server', () async {
      await model.sync(entry);
      server.requests.clear();
      await videos.setWatched(['jf:${entry.id}:ep1'], true);
      await until(() => server.requests.contains('POST /UserPlayedItems/ep1?userId=user1'));
      await videos.setWatched(['jf:${entry.id}:ep1'], false);
      await until(() => server.requests.contains('DELETE /UserPlayedItems/ep1?userId=user1'));
    });
  });

  group('playing', () {
    late FakeVideoEngine engine;
    late PlayerModel music;
    VideoSession? session;

    setUp(() async {
      await model.sync(entry);
      engine = FakeVideoEngine();
      music = PlayerModel(lib, engine: FakeAudioEngine());
      session = null;
    });
    tearDown(() async {
      session?.dispose();
      music.dispose();
      await pumpEventQueue();
    });

    VideoSession start(String item, {Duration stallLimit = const Duration(seconds: 15)}) => session = VideoSession(
          engine: engine,
          videos: videos,
          music: music,
          videoId: 'jf:${entry.id}:$item',
          upNextTick: const Duration(milliseconds: 1),
          tracksSettle: Duration.zero,
          openingTimeout: const Duration(seconds: 1),
          stallLimit: stallLimit,
        );

    test('plays the original from the server with the sign-in in headers, and reports to it', () async {
      final s = start('ep1');
      await until(() => engine.openPath != null);
      expect(engine.openPath, startsWith('http://192.168.0.10:8096/Videos/ep1/stream.mkv?static=true'));
      expect(engine.openPath, isNot(contains('token')));
      expect(engine.openHeaders!['Authorization'], contains('Token="token1"'));
      expect(s.address!.remote, isTrue);
      expect(s.file, isNull); // no seek preview for a stream
      await until(() => server.requests.contains('POST /Sessions/Playing'));
      // The server's subtitle file is added to the choices.
      engine.loaded(length: const Duration(minutes: 50));
      await until(() => engine.calls.any((c) => c.startsWith('sub-add http://192.168.0.10:8096/Videos/ep1/ep1/Subtitles/3/Stream.srt')));
      engine.moveTo(const Duration(minutes: 4));
      engine.setPlaying(false); // paused: where it got to is sent
      await until(() => server.requests.contains('POST /Sessions/Playing/Progress'));
      s.dispose();
      session = null;
      await until(() => server.requests.contains('POST /Sessions/Playing/Stopped'));
      final stopped = server.bodies.lastWhere((b) => b['ItemId'] == 'ep1' && b.length <= 4);
      expect(stopped['PositionTicks'], const Duration(minutes: 4).inMicroseconds * 10);
    });

    test('a video that won\'t play as it is is asked for again as a converted copy', () async {
      final s = start('ep1');
      await until(() => engine.openPath != null);
      engine.fail('unsupported codec');
      await until(() => engine.openPath!.contains('/master.m3u8?'));
      expect(s.address!.converted, isTrue);
      expect(s.problem, isNull);
      // A second failure is reported.
      engine.fail('still no');
      expect(s.problem, contains('Can\'t play this video'));
    });

    // 0.2.7: The Lion King's .avi knew its length but stood still on one picture.
    test('one that knows its length but doesn\'t move is asked for again as a converted copy', () async {
      final s = start('ep1', stallLimit: const Duration(milliseconds: 300));
      await until(() => engine.openPath != null);
      engine.loaded(length: const Duration(minutes: 50));
      await engine.play();
      // Says the resume place, then stands still at 0:00 (a jump isn't playing on).
      engine.moveTo(const Duration(minutes: 40, seconds: 8));
      engine.moveTo(Duration.zero);
      await until(() => engine.openPath!.contains('/master.m3u8?'));
      expect(s.address!.converted, isTrue);
    });

    test('an error before it has started moving: a converted copy, even when its length is known', () async {
      final s = start('ep1');
      await until(() => engine.openPath != null);
      engine.loaded(length: const Duration(minutes: 50));
      engine.fail('Error decoding audio.');
      await until(() => engine.openPath!.contains('/master.m3u8?'));
      expect(s.address!.converted, isTrue);
    });

    test('one that plays on as it is stays as it is', () async {
      final s = start('ep1', stallLimit: const Duration(milliseconds: 300));
      await until(() => engine.openPath != null);
      engine.loaded(length: const Duration(minutes: 50));
      await engine.play();
      engine.moveTo(const Duration(seconds: 1));
      engine.moveTo(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(s.address!.converted, isFalse);
      // A hiccup later on doesn't switch it.
      engine.fail('Error decoding audio.');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(s.address!.converted, isFalse);
    });

    test('a stream that stops half-way isn\'t the end: it carries on from there (0.2.30)', () async {
      final s = start('ep1');
      await until(() => engine.openPath != null);
      engine.loaded(length: const Duration(minutes: 50));
      engine.moveTo(const Duration(minutes: 20));
      void stops() {
        engine.position = const Duration(minutes: 20);
        engine.setPlaying(false);
        engine.endHere();
      }

      engine.calls.clear();
      stops();
      await until(() => engine.calls.any((c) => c.startsWith('open')));
      expect(engine.calls.firstWhere((c) => c.startsWith('open')), endsWith('at 0:20:00.000000'));
      expect(videos.placeOf('jf:${entry.id}:ep1')?.watched, isFalse);
      expect(s.upNext, isNull);
      // The server is still gone: it says so, and doesn't count it as watched or go on to the next.
      await pumpEventQueue();
      engine.loaded(length: const Duration(minutes: 50));
      stops();
      await pumpEventQueue();
      expect(s.problem, contains('connection to the server'));
      expect(s.upNext, isNull);
      final place = videos.placeOf('jf:${entry.id}:ep1');
      expect(place?.watched, isFalse);
      expect(place?.position, const Duration(minutes: 20));
    });

    test('a server that can\'t be signed in to says why', () async {
      await secrets.delete(ServerVideosModel.tokenKey(entry));
      await model.signOut(entry);
      server.up = false;
      final s = start('ep2');
      await until(() => s.problem != null);
      expect(s.problem, contains('Den'));
    });

    test('carries on from the server\'s place', () async {
      start('ep2');
      await until(() => engine.openPath != null);
      expect(engine.calls.first, startsWith('open stream at'));
      expect(isRemoteVideoId('jf:${entry.id}:ep2'), isTrue);
    });

    test('a streamed video keeps a minute ahead, in memory, with a head start (0.2.13+140)', () async {
      start('ep2');
      await until(() => engine.openPath != null);
      // Not on disk: mpv's disk cache ignored the limit and read the whole film (Sony TV, 8 Nov).
      expect(engine.options['cache-on-disk'], 'no');
      expect(engine.options['cache-dir'], '');
      expect(engine.options['cache-secs'], '60');
      expect(engine.options['demuxer-max-bytes'], '${64 * 1024 * 1024}');
      expect(engine.options['demuxer-max-back-bytes'], '${VideoBuffer.streamBehind}');
      expect(engine.options['cache-pause-initial'], 'yes');
      expect(engine.options['cache-pause-wait'], '${VideoBuffer.headStart}');
    });
  });

  test('files on the device keep the engine\'s usual buffer', () {
    final s = Map.fromEntries([for (final (k, v) in VideoBuffer.settings(streamed: false)) MapEntry(k, v)]);
    expect(s['cache-dir'], '');
    expect(s['cache-on-disk'], 'no');
    expect(s['cache-secs'], '${VideoBuffer.noTimeLimit}');
    expect(s['demuxer-max-bytes'], '${32 * 1024 * 1024}');
    expect(s['cache-pause-initial'], 'no');
  });

  test('Test connection signs in to a Jellyfin server, then signs out', () async {
    final ok = await probeServer(ServerType.jellyfin, 'http://192.168.0.10:8096',
        username: 'james', password: 'sesame', client: server.client);
    expect(ok.ok, isTrue);
    expect(ok.message, contains('Signed in to a Jellyfin server called "DESKTOP"'));
    expect(server.tokens, isEmpty); // signed straight out
    final bad = await probeServer(ServerType.jellyfin, 'http://192.168.0.10:8096',
        username: 'james', password: 'wrong', client: server.client);
    expect(bad.ok, isFalse);
    expect(bad.message, contains('couldn\'t sign in'));
  });

  test('a Jellyfin item becomes a video, a picture-less one too', () {
    final made = videoFromJellyfin(
      {'Id': 'v9', 'Type': 'Video', 'Name': 'Birthday', 'Container': 'mov,mp4'},
      serverKey: 's1',
      view: const JellyfinView('home', 'Home videos', 'homevideos'),
      pictureDir: dir.path,
    )!;
    expect(made.video.id, 'jf:s1:v9');
    expect(made.video.collection, 'Home videos');
    expect(made.video.format, 'MOV');
    // Part 8: a home-videos library's name is its videos' type.
    expect(made.video.category, 'Home videos');
    expect(made.pictures, isEmpty);
    expect(remoteServerOf(made.video.id), 's1');
    expect(remoteItemOf(made.video.id), 'v9');
    expect(videoFromJellyfin({'Id': 'x', 'Type': 'Series'}, serverKey: 's1', view: const JellyfinView('a', 'A', null), pictureDir: dir.path),
        isNull);
    final place = placeFromJellyfin({'PlaybackPositionTicks': 0, 'Played': false});
    expect(place, isNull);
    expect(VideoPlace(position: Duration.zero, updatedMs: 1).watched, isFalse);
  });

  // 14 Nov 2026, the user: "Some videos don't show with the subtitles when they are turned on".
  test('every subtitle is known: files beside it, text inside it, and picture ones', () {
    final made = videoFromJellyfin(
      {
        'Id': 'f1',
        'Type': 'Movie',
        'Name': 'Akira',
        'MediaSources': [
          {
            'Container': 'mkv',
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
              {'Type': 'Subtitle', 'Codec': 'ass', 'Index': 2, 'IsExternal': false, 'Language': 'eng', 'DisplayTitle': 'English - ASS'},
              {'Type': 'Subtitle', 'Codec': 'PGSSUB', 'Index': 3, 'IsExternal': false, 'Language': 'jpn', 'DisplayTitle': 'Japanese - PGSSUB'},
              {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 4, 'IsExternal': true, 'Language': 'fre', 'DisplayTitle': 'French - SRT'},
              {'Type': 'Subtitle', 'Codec': 'mov_text', 'Index': 5, 'IsExternal': false},
            ],
          },
        ],
      },
      serverKey: 's1',
      view: const JellyfinView('films', 'Films', 'movies'),
      pictureDir: dir.path,
    )!;
    final infos = [for (final s in made.video.subtitles) serverSubtitleInfo(s)!];
    expect([for (final t in infos) (t.index, t.format, t.embedded)], [(2, 'ass', true), (3, null, true), (4, 'srt', false)]);
    // Downloads still fetch just the file beside it.
    expect(serverSubtitleFiles(made.video).map((s) => serverSubtitle(s)!.index), [4]);
    expect(isPictureSubtitleCodec('hdmv_pgs_subtitle'), isTrue);
    expect(isPictureSubtitleCodec('subrip'), isFalse);
  });

  test('a converted copy can have a picture subtitle drawn in by the server', () {
    final c = JellyfinClient(baseUrl: 'http://den:8096', deviceId: 'd1', token: 't', userId: 'u');
    final plain = c.hlsUri('f1', maxHeight: 1080).queryParameters;
    expect(plain.containsKey('SubtitleStreamIndex'), isFalse);
    final burned = c.hlsUri('f1', maxHeight: 1080, burnSubtitle: 3).queryParameters;
    expect(burned['SubtitleStreamIndex'], '3');
    expect(burned['SubtitleMethod'], 'Encode');
    c.close();
  });

  test('searches ignore accents (14 Nov 2026: "pokemon" found nothing)', () {
    expect(searchText('Pokémon: The First Movie'), 'pokemon: the first movie');
    expect(titleMatches('Pokémon 3', 'pokemon'), isTrue);
    expect(titleMatches('Pokemon 3', 'Pokémon'), isTrue);
    expect(titleMatches('Amélie', 'AMELIE'), isTrue);
    expect(titleMatches('Snatch', 'pokemon'), isFalse);
  });
}

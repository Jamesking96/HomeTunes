// 0.2.35: signing in to Jellyfin with a code (Quick Connect), approving another device's code, and
// finding the server on the home network. A pretend server gives codes like the user's Jellyfin 12.3.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/jellyfin_client.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/server_finder.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/subsonic_client.dart' show hideSecrets;
import 'package:hometunes/state/jellyfin_code_sign_in.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/screens/settings/server_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

class FakeJellyfin {
  bool enabled = true, up = true, forgotten = false;
  String? approvedAs;
  final tokens = <String, String>{}; // token → user
  final requests = <String>[];
  int codes = 0;

  http.Response json(Object? body) => http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

  late final client = MockClient((r) async {
    requests.add('${r.method} ${r.url}');
    if (!up) throw const SocketException('refused');
    final token = RegExp(r'Token="([^"]+)"').firstMatch(r.headers['Authorization'] ?? '')?.group(1);
    switch (r.url.path) {
      case '/QuickConnect/Enabled':
        return json(enabled);
      case '/QuickConnect/Initiate':
        expect(r.headers['Authorization'], contains('DeviceId="hometunes-'));
        codes++;
        return json({'Code': '12345$codes', 'Secret': 'hush$codes', 'Authenticated': false});
      case '/QuickConnect/Connect':
        if (forgotten || r.url.queryParameters['secret'] != 'hush$codes') return http.Response('', 404);
        return json({'Authenticated': approvedAs != null, 'Secret': 'hush$codes', 'Code': '12345$codes'});
      case '/Users/AuthenticateWithQuickConnect':
        expect((jsonDecode(r.body) as Map)['Secret'], 'hush$codes');
        final t = 'token${tokens.length + 1}';
        tokens[t] = approvedAs!;
        return json({'AccessToken': t, 'ServerId': 'srv', 'User': {'Id': 'id-$approvedAs', 'Name': approvedAs}});
      case '/Users/AuthenticateByName':
        final b = jsonDecode(r.body) as Map;
        if (b['Pw'] != 'sesame') return http.Response('', 401);
        final t = 'token${tokens.length + 1}';
        tokens[t] = '${b['Username']}';
        return json({'AccessToken': t, 'ServerId': 'srv', 'User': {'Id': 'id-${b['Username']}', 'Name': b['Username']}});
    }
    if (token == null || !tokens.containsKey(token)) return http.Response('', 401);
    switch (r.url.path) {
      case '/QuickConnect/Authorize':
        if (r.url.queryParameters['code'] != '12345$codes') return http.Response('', 404);
        approvedAs = tokens[token];
        return json(true);
      case '/Sessions/Logout':
        tokens.remove(token);
        return http.Response('', 204);
      case '/UserViews':
        return json({'Items': [{'Id': 'films', 'Name': 'Films', 'CollectionType': 'movies'}]});
      case '/Items':
        return json({
          'Items': [
            {'Id': 'film1', 'Type': 'Movie', 'Name': 'A Quiet Harbour', 'RunTimeTicks': 60000000000, 'MediaSources': [{'Container': 'mp4'}]},
          ],
          'TotalRecordCount': 1,
        });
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
  late ServerVideosModel model;
  late FakeJellyfin server;
  const url = 'http://192.168.0.10:8096';

  ServerVideosModel make() => ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets,
      httpClient: () => server.client, deviceName: 'Test TV');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_code');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    secrets = MemorySecretStore();
    lib = LibraryModel(storage, secrets: secrets);
    servers = ServersModel(storage, lib);
    videos = VideoLibraryModel(storage, lib);
    server = FakeJellyfin();
    model = make();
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

  JellyfinCodeSignIn ask([String at = url]) => JellyfinCodeSignIn(
      urls: [at], makeClient: (b) => JellyfinClient(baseUrl: b, deviceId: 'hometunes-x', httpClient: server.client), every: const Duration(milliseconds: 5));

  /// A server added with a code, as [user].
  Future<ServerEntry> addByCode(String user) async {
    server.approvedAs = user;
    final q = ask();
    await q.start();
    await until(() => q.step == CodeStep.done);
    model.holdCode(url, q.result!);
    final s = await servers.add(type: ServerType.jellyfin, name: 'Den', url: url, username: q.result!.username, uses: {MediaKind.videos});
    await model.finishCode(s);
    q.dispose();
    server.approvedAs = null;
    return s;
  }

  group('the code', () {
    test('shows, waits, and gives the sign-in of whoever approves it', () async {
      final q = ask();
      addTearDown(q.dispose);
      await q.start();
      expect((q.step, q.code), (CodeStep.waiting, '123451'));
      server.up = false; // away for a moment: it keeps asking
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(q.step, CodeStep.waiting);
      server.up = true;
      server.approvedAs = 'sam';
      await until(() => q.step == CodeStep.done);
      expect(q.result!.username, 'sam');
      expect(q.result!.base, url);
    });

    test('run out: says so, and a new one works', () async {
      final q = ask();
      addTearDown(q.dispose);
      await q.start();
      server.forgotten = true;
      await until(() => q.step == CodeStep.problem);
      expect(q.problem, contains('ran out'));
      server.forgotten = false;
      await q.start();
      expect((q.step, q.code), (CodeStep.waiting, '123452'));
    });

    test('cancelled: nothing more is asked', () async {
      final q = ask();
      await q.start();
      q.dispose();
      final n = server.requests.length;
      server.approvedAs = 'sam';
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(server.requests.length, n);
      expect(server.tokens, isEmpty);
    });

    test('switched off on the server, away, and plain http over the internet: each says why', () async {
      for (final (set, at, why) in [
        (() => server.enabled = false, url, 'switched off'),
        (() => server.up = false, url, 'Couldn\'t reach'),
        (() {}, 'http://media.example.com', 'plain http'),
      ]) {
        server = FakeJellyfin();
        set();
        final q = ask(at);
        await q.start();
        expect(q.step, CodeStep.problem);
        expect(q.problem, contains(why));
        if (why == 'plain http') expect(server.requests, isEmpty);
        q.dispose();
      }
    });

    test('the secret never shows in an error', () {
      expect(hideSecrets('GET http://a/QuickConnect/Connect?secret=hush1'), isNot(contains('hush1')));
    });
  });

  group('the server', () {
    test('is read straight away, with no password asked for or saved, and the token only in protected storage', () async {
      await model.load();
      final s = await addByCode('sam');
      expect(model.okFor(servers.byId(s.id)!), isTrue);
      expect(videos.videos, hasLength(1));
      expect(server.requests.where((r) => r.contains('AuthenticateByName')), isEmpty);
      expect(server.tokens, hasLength(1));
      expect(await servers.passwordOf(s), '');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (final f in storage.root.listSync(recursive: true).whereType<File>()) {
        final text = f.readAsStringSync();
        expect(text, isNot(contains('token1')), reason: f.path);
        expect(text, isNot(contains('hush')), reason: f.path);
      }
      // Next time HomeTunes opens, the same sign-in is used.
      final again = make();
      addTearDown(again.dispose);
      await again.load();
      await again.sync(s);
      expect(again.okFor(s), isTrue);
      expect(server.tokens, hasLength(1));
    });

    test('a sign-in that ended asks for a code, never sends a blank password, and a new code mends it', () async {
      await model.load();
      final s = await addByCode('sam');
      server.tokens.clear();
      await model.sync(s);
      expect(model.okFor(s), isFalse);
      expect(model.statusFor(s), contains('Sign in with a code'));
      await model.syncAll();
      expect(server.requests.where((r) => r.contains('AuthenticateByName')), isEmpty);

      server.approvedAs = 'sam';
      final q = ask();
      addTearDown(q.dispose);
      await q.start();
      await until(() => q.step == CodeStep.done);
      model.holdCode(s.url, q.result!);
      await servers.update(s.copyWith(username: 'sam'), password: '');
      await model.finishCode(s);
      expect(model.okFor(s), isTrue);
    });

    test('signed out here: says to use a code', () async {
      await model.load();
      final s = await addByCode('sam');
      await model.signOut(s);
      expect(model.statusFor(s), contains('Sign in with a code'));
      expect(server.tokens, isEmpty);
    });

    test('approved by someone else: it becomes theirs', () async {
      await model.load();
      final s = await addByCode('sam');
      server.approvedAs = 'ana';
      final q = ask();
      addTearDown(q.dispose);
      await q.start();
      await until(() => q.step == CodeStep.done);
      model.holdCode(s.url, q.result!);
      await servers.update(s.copyWith(username: q.result!.username), password: '');
      final now = servers.byId(s.id)!;
      await model.finishCode(now);
      expect(now.username, 'ana');
      expect(model.okFor(now), isTrue);
      expect(await secrets.read(ServerVideosModel.tokenKey(now)), 'token2');
      expect(await secrets.read(ServerVideosModel.tokenKey(s)), isNull);
    });
  });

  test('approving another device\'s code: as this user, with spaces allowed; wrong ones say so', () async {
    await model.load();
    final s = await addByCode('sam');
    final other = ask();
    addTearDown(other.dispose);
    await other.start();
    expect(await model.approveCode(s, '12'), contains('6 digits'));
    expect(await model.approveCode(s, '999999'), contains('doesn\'t know that code'));
    expect(await model.approveCode(s, '123 45${server.codes}'), isNull);
    await until(() => other.step == CodeStep.done);
    expect(other.result!.username, 'sam');
    server.tokens.clear();
    expect(await model.approveCode(s, '123456'), contains('Sign in here first'));
  });

  group('finding servers', () {
    List<int> says(Object o) => utf8.encode(jsonEncode(o));

    test('reads Jellyfin\'s answer, using the address it came from', () {
      final f = readFinderAnswer(says({'Address': 'http://10.2.0.2:8096/', 'Id': 'a', 'Name': 'Den'}), '192.168.0.31')!;
      expect((f.id, f.name, f.url), ('a', 'Den', 'http://192.168.0.31:8096'));
      expect(readFinderAnswer(says({'Address': 'https://jf.example.com', 'Id': 'a', 'Name': ''}), '192.168.0.31')!.url, 'https://jf.example.com');
    });

    test('anything else is left alone', () {
      for (final bad in [utf8.encode('hello'), says([1]), says({'Id': 'a'}), says({'Id': 'a', 'Address': 'file:///c:/x'}), says({'Id': 'a', 'Address': 'x' * 5000})]) {
        expect(readFinderAnswer(bad, '192.168.0.31'), isNull);
      }
    });
  });

  testWidgets('Add a server: choose the one found, sign in with a code, and it\'s saved', (tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    servers.find = () async => const [FoundServer(id: 'a', name: 'Den', url: url)];
    await tester.runAsync(model.load);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider.value(value: servers),
        ChangeNotifierProvider.value(value: model),
        ChangeNotifierProvider.value(value: videos),
      ],
      child: const MaterialApp(home: Scaffold(body: ServerSettings())),
    ));
    await tester.tap(find.byKey(const ValueKey('add-videos-server')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('found-a')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('server-code')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('123 451'), findsOneWidget);
    server.approvedAs = 'sam';
    await tester.runAsync(() async {
      await tester.pump(const Duration(seconds: 3)); // the next look
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
      }
    });
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AlertDialog), findsNothing);
    final s = servers.all.single;
    expect((s.name, s.url, s.username), ('Den', url, 'sam'));
    expect(model.okFor(s), isTrue);

    // Its menu has both.
    await tester.tap(find.byKey(ValueKey('server-menu-${s.id}-videos')));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sign in with a code…'), findsOneWidget);
    await tester.tap(find.text('Approve a device…'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('signed in to Den as sam'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}

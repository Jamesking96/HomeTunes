// 0.2.36: setting a new device up from one that's signed in. Two sets of models in one test, talking
// over a real socket on this PC, with a pretend Jellyfin (Quick Connect) and Audiobookshelf.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/server_probe.dart';
import 'package:hometunes/services/setup_link.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/device_setup.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/listening_model.dart';
import 'package:hometunes/state/profiles_model.dart';
import 'package:hometunes/state/server_books.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/screens/settings/server_settings.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

const jfUrl = 'http://192.168.0.10:8096', absUrl = 'http://192.168.0.10:13378';

/// Both pretend servers.
class Servers {
  final jfTokens = <String, ({String user, String device})>{};
  final codes = <String, ({String secret, String device})>{}; // code → …
  final approved = <String, String>{}; // secret → user
  final absTokens = <String, String>{}; // refresh token → user
  final log = <String>[];
  int n = 0;
  bool quickConnect = true;

  http.Response json(Object? b) => http.Response(jsonEncode(b), 200, headers: {'content-type': 'application/json'});
  String jwt() => '${base64Url.encode(utf8.encode('{}'))}.${base64Url.encode(utf8.encode(jsonEncode({'exp': 4102444800, 'n': n++})))}.x';

  late final client = MockClient((r) async {
    log.add('${r.method} ${r.url.host}:${r.url.port}${r.url.path}');
    final auth = r.headers['Authorization'] ?? r.headers['authorization'] ?? '';
    if (r.url.port == 13378) {
      switch (r.url.path) {
        case '/status':
          return json({'app': 'audiobookshelf', 'serverVersion': '2.30.0'});
        case '/login':
          final b = jsonDecode(r.body) as Map;
          if (b['password'] != 'pa55-shelf') return http.Response('', 401);
          final t = 'refresh${n++}';
          absTokens[t] = b['username'] as String;
          return json({'user': {'id': 'u', 'username': b['username'], 'accessToken': jwt(), 'refreshToken': t}});
        case '/auth/refresh':
          final user = absTokens.remove(r.headers['x-refresh-token']);
          if (user == null) return http.Response('', 401);
          final t = 'refresh${n++}';
          absTokens[t] = user;
          return json({'user': {'id': 'u', 'username': user, 'accessToken': jwt(), 'refreshToken': t}});
        case '/logout':
          absTokens.remove(r.headers['x-refresh-token']);
          return json({});
        case '/api/libraries':
          return json({'libraries': []});
        case '/api/me':
          return json({'mediaProgress': []});
      }
      return http.Response('', 404);
    }
    final device = RegExp(r'DeviceId="([^"]+)"').firstMatch(auth)?.group(1) ?? '';
    final me = jfTokens[RegExp(r'Token="([^"]+)"').firstMatch(auth)?.group(1)];
    switch (r.url.path) {
      case '/QuickConnect/Enabled':
        return json(quickConnect);
      case '/QuickConnect/Initiate':
        final code = '${100000 + n++}';
        codes[code] = (secret: 'hush$code', device: device);
        return json({'Code': code, 'Secret': 'hush$code'});
      case '/QuickConnect/Connect':
        return json({'Authenticated': approved.containsKey(r.url.queryParameters['secret'])});
      case '/Users/AuthenticateWithQuickConnect':
        final user = approved[(jsonDecode(r.body) as Map)['Secret']]!;
        final t = 'jf${n++}';
        jfTokens[t] = (user: user, device: device);
        return json({'AccessToken': t, 'ServerId': 's', 'User': {'Id': 'id-$user', 'Name': user}});
    }
    if (me == null) return http.Response('', 401);
    switch (r.url.path) {
      case '/QuickConnect/Authorize':
        final c = codes[r.url.queryParameters['code']];
        if (c == null) return http.Response('', 404);
        approved[c.secret] = me.user;
        return json(true);
      case '/UserViews':
        return json({'Items': []});
    }
    return http.Response('', 404);
  });
}

/// One device's models.
class Device {
  Device(this.name, this.net) {
    dir = Directory.systemTemp.createTempSync('hometunes_setup_$name');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    lib = LibraryModel(storage, secrets: secrets);
    servers = ServersModel(storage, lib);
    videos = VideoLibraryModel(storage, lib);
    profiles = ProfilesModel(storage);
    jellyfin = ServerVideosModel(storage: storage, servers: servers, videos: videos, secrets: secrets, httpClient: () => net.client, deviceName: name);
    books = ServerBooksModel(storage: storage, servers: servers, library: lib, listening: ListeningModel(storage), secrets: secrets, httpClient: () => net.client);
  }
  final String name;
  final Servers net;
  final secrets = MemorySecretStore();
  late final Directory dir;
  late final Storage storage;
  late final LibraryModel lib;
  late final ServersModel servers;
  late final VideoLibraryModel videos;
  late final ProfilesModel profiles;
  late final ServerVideosModel jellyfin;
  late final ServerBooksModel books;

  Future<void> load() async {
    await profiles.load();
    await jellyfin.load();
    await books.load();
  }

  String allFiles() => [for (final f in storage.root.listSync(recursive: true).whereType<File>()) f.readAsStringSync()].join('\n');

  Future<void> close() async {
    jellyfin.dispose();
    books.dispose();
    await videos.settle();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

Future<void> until(bool Function() ok, [String? what]) async {
  for (var i = 0; i < 1000 && !ok(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ok(), isTrue, reason: what);
}

final here = InternetAddress.loopbackIPv4;

void main() {
  group('the line between them', () {
    Future<(SetupLink, SetupLink)> pair() async {
      final server = await ServerSocket.bind(here, 0);
      final there = server.first.then((s) => SetupLink.meet(s, name: 'New TV', connecting: false));
      final mine = await SetupLink.meet(await Socket.connect(here, server.port), name: 'PC', connecting: true);
      final other = await there;
      unawaited(server.close());
      return (mine, other);
    }

    test('both show the same six digits, each other\'s name, and messages go both ways in order', () async {
      final (a, b) = await pair();
      expect(a.digits, b.digits);
      expect(a.digits, matches(r'^\d{6}$'));
      expect((a.peerName, b.peerName), ('New TV', 'PC'));
      for (var i = 0; i < 20; i++) {
        unawaited(a.send({'type': 'x', 'n': i}));
      }
      for (var i = 0; i < 20; i++) {
        expect((await b.next(const {'x'}))['n'], i);
      }
      await b.send({'type': 'y'});
      await a.next(const {'y'});
      a.close();
      await expectLater(b.next(const {'x'}), throwsA(isA<SetupException>()));
    });

    test('different every time', () async {
      final seen = <String>{};
      for (var i = 0; i < 5; i++) {
        final (a, b) = await pair();
        seen.add(a.digits);
        a.close();
        b.close();
      }
      expect(seen.length, greaterThan(1));
    });

    /// Someone in between, passing everything on after [change].
    Future<(Future<SetupLink>, Future<SetupLink>)> through(List<int> Function(bool fromA, int n, List<int> frame) change) async {
      final server = await ServerSocket.bind(here, 0), middle = await ServerSocket.bind(here, 0);
      final b = server.first.then((s) => SetupLink.meet(s, name: 'B', connecting: false));
      middle.listen((left) async {
        final right = await Socket.connect(here, server.port);
        void pass(Socket from, Socket to, bool fromA) {
          var buffer = <int>[];
          var n = 0;
          from.listen((d) {
            buffer.addAll(d);
            while (buffer.length >= 4) {
              final len = ByteData.sublistView(Uint8List.fromList(buffer.sublist(0, 4))).getUint32(0);
              if (buffer.length < 4 + len) break;
              final out = change(fromA, n++, buffer.sublist(4, 4 + len));
              to.add((ByteData(4)..setUint32(0, out.length)).buffer.asUint8List());
              to.add(out);
              buffer = buffer.sublist(4 + len);
            }
          }, onDone: to.destroy, onError: (_) => to.destroy());
        }

        pass(left, right, true);
        pass(right, left, false);
      });
      addTearDown(server.close);
      addTearDown(middle.close);
      return (SetupLink.meet(await Socket.connect(here, middle.port), name: 'A', connecting: true), b);
    }

    test('a changed key is noticed: the seal doesn\'t fit', () async {
      final (a, b) = await through((fromA, n, f) {
        if (!fromA || n != 1) return f;
        final j = jsonDecode(utf8.decode(f)) as Map;
        return utf8.encode(jsonEncode({...j, 'number': base64Encode(List.filled(32, 7))}));
      });
      unawaited(a.then((l) => l.close(), onError: (_) {}));
      await expectLater(b, throwsA(isA<SetupException>()));
    });

    test('a key changed the other way gives different digits', () async {
      final (a, b) = await through((fromA, n, f) {
        if (fromA || n != 0) return f;
        final j = jsonDecode(utf8.decode(f)) as Map;
        return utf8.encode(jsonEncode({...j, 'number': base64Encode(List.filled(32, 7))}));
      });
      final la = await a, lb = await b;
      expect(la.digits, isNot(lb.digits));
      unawaited(la.send({'type': 'x'}));
      await expectLater(lb.next(const {'x'}), throwsA(isA<SetupException>())); // nor can it be read
      la.close();
    });

    test('a changed message is refused, and nothing is readable on the way', () async {
      final passed = <int>[];
      final (a, b) = await through((fromA, n, f) {
        if (!fromA || n < 2) return f;
        passed.addAll(f);
        return n == 3 ? ([...f]..[0] ^= 1) : f;
      });
      final la = await a, lb = await b;
      await la.send({'type': 'x', 'password': 'sesame-in-clear'});
      await la.send({'type': 'x'});
      expect((await lb.next(const {'x'}))['password'], 'sesame-in-clear');
      await expectLater(lb.next(const {'x'}), throwsA(isA<SetupException>()));
      expect(utf8.decode(passed, allowMalformed: true), isNot(contains('sesame')));
      la.close();
    });

    test('only the home network', () {
      for (final ok in ['192.168.0.32', '10.0.0.4', '172.20.1.1', '127.0.0.1']) {
        expect(isHomeAddress(InternetAddress(ok)), isTrue, reason: ok);
      }
      for (final no in ['8.8.8.8', '100.64.0.9', '172.32.0.1']) {
        expect(isHomeAddress(InternetAddress(no)), isFalse, reason: no);
      }
    });

    test('a waiting device answers when asked, by name', () async {
      final b = await SetupBeacon.open(name: 'New TV', onSocket: (s) => s.destroy(), port: 0);
      addTearDown(b.close);
      final u = await RawDatagramSocket.bind(here, 0);
      addTearDown(u.close);
      final got = Completer<WaitingDevice?>();
      u.listen((e) {
        final d = e == RawSocketEvent.read ? u.receive() : null;
        if (d != null && !got.isCompleted) got.complete(SetupFinder.readAnswer(d.data, d.address));
      });
      u.send(utf8.encode('who?'), here, b.port); // ignored
      // Asked again until it answers, as SetupFinder does (a message can be lost).
      final again = Timer.periodic(const Duration(milliseconds: 100), (_) => u.send(utf8.encode('HomeTunes setup? 1'), here, b.port));
      addTearDown(again.cancel);
      expect((await got.future.timeout(const Duration(seconds: 15)))!.name, 'New TV');
    });
  });

  test('an address that only means this device is changed for the other', () {
    expect(addressForOthers('http://localhost:8096', '192.168.0.31'), 'http://192.168.0.31:8096');
    expect(addressForOthers('127.0.0.1:8096', '192.168.0.31'), 'http://192.168.0.31:8096');
    expect(addressForOthers('https://jf.example.com', '192.168.0.31'), 'https://jf.example.com');
  });

  group('setting up', () {
    late Servers net;
    late Device pc, tv;
    late SetupReceiver receiver;
    late SetupSender sender;

    setUp(() async {
      net = Servers();
      pc = Device('PC', net);
      tv = Device('TV', net);
      await pc.load();
      await tv.load();
    });
    tearDown(() async {
      sender.dispose();
      receiver.dispose();
      await pc.close();
      await tv.close();
    });

    /// The PC signed in to both servers as sam (Jellyfin with a token, Audiobookshelf with its password).
    Future<void> signedIn({Storage? also}) async {
      net.jfTokens['pc-sam'] = (user: 'sam', device: 'pc');
      final jf = await pc.servers.add(type: ServerType.jellyfin, name: 'Den', url: jfUrl, username: 'sam', uses: {MediaKind.videos});
      final book = await pc.servers.add(type: ServerType.audiobookshelf, name: 'Shelf', url: absUrl, username: 'sam', password: 'pa55-shelf', uses: {MediaKind.audiobooks});
      await pc.secrets.write(ServerVideosModel.tokenKey(jf), 'pc-sam');
      final own = also ?? pc.storage;
      final j = (await own.read('server_videos.json') as Map?) ?? {};
      await own.write('server_videos.json', {...j, 'servers': {jf.id: {'base': jfUrl, 'userId': 'id-sam'}}});
      if (also == null) await pc.jellyfin.load();
      expect(book.id, isNot(jf.id)); // (added in the same moment)
      // The PC's own Audiobookshelf sign-in, made as it was added, doesn't count below.
      await until(() => net.absTokens.isNotEmpty && !pc.books.isSyncing(book));
      net.absTokens.clear();
      net.log.clear();
    }

    Future<void> meet({bool confirm = true}) async {
      receiver = SetupReceiver(servers: tv.servers, jellyfin: tv.jellyfin, books: tv.books, profiles: tv.profiles, storage: tv.storage,
          deviceName: 'TV', port: 0, codeEvery: const Duration(milliseconds: 10));
      await receiver.start();
      sender = SetupSender(servers: pc.servers, jellyfin: pc.jellyfin, profiles: pc.profiles, deviceName: 'PC', makeHttp: () => net.client, port: receiver.listeningOn!);
      await sender.connect((id: 'x', name: 'TV', address: here));
      await until(() => receiver.step == SetupStep.comparing);
      expect(sender.step, SetupStep.comparing);
      expect(sender.digits, receiver.digits);
      if (confirm) receiver.digitsMatch();
    }

    test('one person: both servers are signed in, with sign-ins of the new device\'s own and no password', () async {
      await signedIn();
      await meet();
      expect(tv.servers.all, isEmpty); // nothing before the digits are checked
      await sender.digitsMatch();
      expect(sender.signIns.map((s) => (s.what, s.cannot)), [('Den', null), ('Shelf', null)]);
      await sender.send(sender.signIns);
      await until(() => receiver.step == SetupStep.done, receiver.problem);
      expect(sender.step, SetupStep.done, reason: sender.problem);
      expect(sender.results.every((r) => r.ok), isTrue, reason: '${sender.results}');
      expect(receiver.tookAbs, isTrue);

      final den = tv.servers.all.firstWhere((s) => s.type == ServerType.jellyfin);
      final shelf = tv.servers.all.firstWhere((s) => s.type == ServerType.audiobookshelf);
      expect((den.name, den.url, den.username), ('Den', jfUrl, 'sam'));
      expect(den.uses, {MediaKind.videos});
      await until(() => tv.jellyfin.okFor(den) == true && tv.books.okFor(shelf) == true, '${tv.jellyfin.statusFor(den)} / ${tv.books.statusFor(shelf)}');
      final token = await tv.secrets.read(ServerVideosModel.tokenKey(den));
      expect(token, isNot('pc-sam'));
      // Test connection uses the sign-ins it has (the test TV, 27 Dec: a false red mark).
      tv.servers.probe = (type, url, {username = '', password = ''}) async {
        expect((username, password), ('', '')); // nothing to turn down
        return ProbeResult(true, 'Found a server.', url: url);
      };
      for (final s in [den, shelf]) {
        final r = await tv.servers.test(s);
        expect((r.ok, r.message), (true, 'Signed in to a server.'));
      }
      expect(net.jfTokens[token]!.device, tv.jellyfin.deviceId);
      expect(await tv.servers.passwordOf(shelf), '');
      expect(tv.secrets.values.values, isNot(contains('pa55-shelf')));
      expect(net.absTokens, hasLength(1)); // the one handed over (renewed once), nothing left behind
      await Future<void>.delayed(const Duration(milliseconds: 100));
      for (final secret in [token!, 'hush', 'refresh', 'pa55-shelf']) {
        expect(tv.allFiles(), isNot(contains(secret)), reason: secret);
      }

      // Later the handed-over sign-in has run out: says what to do, and sends no blank password.
      net.absTokens.clear();
      final again = ServerBooksModel(storage: tv.storage, servers: tv.servers, library: tv.lib, listening: ListeningModel(tv.storage), secrets: tv.secrets, httpClient: () => net.client);
      addTearDown(again.dispose);
      await again.load();
      net.log.clear();
      await again.sync(shelf);
      expect(again.statusFor(shelf), contains('from another device again'));
      expect(net.log.where((l) => l.contains('/login')), isEmpty);
    });

    test('several people: profiles are made on the new device, each with their own sign-in and PIN', () async {
      const pin = '0123456789abcdef0123456789abcdef:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      await pc.storage.write('profiles.json', {
        'on': true,
        'last': 'p1',
        'profiles': [
          {'id': 'p1', 'name': 'Sam', 'colour': '#4FC3F7', 'icon': 'music'},
          {'id': 'p2', 'name': 'Ana', 'colour': '#81C784', 'icon': 'star', 'pin': pin},
        ],
      });
      await pc.profiles.load();
      final sam = pc.storage.forProfile('p1'), ana = pc.storage.forProfile('p2');
      await pc.servers.usePersonal(sam, split: true);
      pc.jellyfin.storage = sam;
      await signedIn(also: sam);
      await pc.jellyfin.load();
      final jf = pc.servers.all.firstWhere((s) => s.type == ServerType.jellyfin);
      await pc.servers.putSignIn(ana, jf.id, 'ana');
      net.jfTokens['pc-ana'] = (user: 'ana', device: 'pc2');
      await pc.secrets.write(ServerVideosModel.tokenKey(jf.copyWith(username: 'ana')), 'pc-ana');

      await meet();
      await sender.digitsMatch();
      expect(sender.signIns.map((s) => s.what), ['Den · Sam', 'Shelf · Sam', 'Den · Ana']);
      await sender.send(sender.signIns);
      await until(() => receiver.step == SetupStep.done, receiver.problem);
      expect(sender.results.every((r) => r.ok), isTrue, reason: '${sender.results}');
      expect(receiver.turnsProfilesOn, isTrue);
      expect(tv.profiles.on, isFalse); // not until the results have been seen

      final theirs = tv.profiles.byName('Ana')!;
      expect((theirs.icon, theirs.colour, theirs.pin), ('star', 0xFF81C784, pin));
      expect(tv.profiles.byId(tv.profiles.last)!.name, 'Sam');
      final den = tv.servers.all.firstWhere((s) => s.type == ServerType.jellyfin);
      expect(den.username, 'sam');
      final box = tv.storage.forProfile(theirs.id);
      expect((await tv.servers.signInsOf(box)).map((x) => (x.server.id, x.server.username)), [(den.id, 'ana')]);
      final kept = await box.read('server_videos.json') as Map;
      expect((kept['servers'] as Map)[den.id], {'base': jfUrl, 'userId': 'id-ana', 'byCode': true});
      final token = await tv.secrets.read(ServerVideosModel.tokenKey(den.copyWith(username: 'ana')));
      expect(net.jfTokens[token], (user: 'ana', device: kept['deviceId']));
      expect(kept['deviceId'], isNot(tv.jellyfin.deviceId));

      await receiver.finish();
      expect(tv.profiles.on, isTrue);
      expect(tv.profiles.current!.name, 'Sam');
      expect(tv.profiles.profiles, hasLength(2));
    });

    test('someone already there keeps their profile, and only what\'s chosen is sent', () async {
      await signedIn();
      final old = await tv.servers.add(type: ServerType.jellyfin, name: 'Mine', url: '$jfUrl/', username: 'old', password: 'x', uses: {MediaKind.music});
      await meet();
      await sender.digitsMatch();
      await sender.send([sender.signIns.first]);
      await until(() => receiver.step == SetupStep.done, receiver.problem);
      final s = tv.servers.all.single;
      expect((s.id, s.name, s.username), (old.id, 'Mine', 'sam'));
      expect(s.uses, {MediaKind.music});
      expect(receiver.tookAbs, isFalse);
      expect(net.absTokens, isEmpty);
    });

    test('one server that can\'t be done doesn\'t stop the other, and says why on both', () async {
      net.quickConnect = false;
      await signedIn();
      await meet();
      await sender.digitsMatch();
      await sender.send(sender.signIns);
      await until(() => receiver.step == SetupStep.done, receiver.problem);
      expect(sender.results.map((r) => r.ok), [false, true]);
      expect(sender.results.first.text, contains('switched off'));
      expect(receiver.results.first.text, contains('switched off'));
      expect(tv.servers.all.single.type, ServerType.audiobookshelf);
    });

    test('nothing sent is taken until the digits are confirmed on the new device too', () async {
      await signedIn();
      await meet(confirm: false);
      await sender.digitsMatch();
      final sending = sender.send(sender.signIns);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(receiver.step, SetupStep.comparing);
      expect(tv.servers.all, isEmpty);
      expect(net.log.where((l) => l.contains('Quick')), isEmpty);
      receiver.digitsMatch();
      await sending;
      expect(sender.results.every((r) => r.ok), isTrue, reason: '${sender.results}');
    });

    testWidgets('the two screens: digits on both, tick, Send, and the Audiobookshelf warning', (tester) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump(const Duration(milliseconds: 25));
        }
      }

      Widget screen(Device d, Widget dialog) => MultiProvider(
            providers: [...libraryProviders(d.lib), ChangeNotifierProvider<ProfilesModel?>.value(value: d.profiles)],
            child: MaterialApp(home: Scaffold(body: dialog)),
          );
      await tester.runAsync(signedIn);
      receiver = SetupReceiver(servers: tv.servers, jellyfin: tv.jellyfin, books: tv.books, profiles: tv.profiles, storage: tv.storage,
          deviceName: 'TV', port: 0, codeEvery: const Duration(milliseconds: 10));
      final r = receiver;
      await tester.runAsync(r.start);
      final s = SetupSender(servers: pc.servers, jellyfin: pc.jellyfin, profiles: pc.profiles, deviceName: 'PC', makeHttp: () => net.client, port: r.listeningOn!);
      await tester.pumpWidget(screen(pc, SetupSenderDialog(model: s)));
      expect(find.textContaining('Looking on your home network'), findsOneWidget);
      await tester.runAsync(() => s.connect((id: 'x', name: 'TV', address: here)));
      await settle();
      expect(find.text(spacedCode(r.digits!)), findsOneWidget);
      expect(find.text('Does TV show the same digits?'), findsOneWidget);
      r.digitsMatch();
      await tester.tap(find.byKey(const ValueKey('setup-match')));
      await settle();
      expect(find.text(absSetupWarning), findsOneWidget);
      // Unticking Audiobookshelf takes the warning away; ticked again, it's back.
      await tester.tap(find.text('Shelf'));
      await tester.pump();
      expect(find.text(absSetupWarning), findsNothing);
      await tester.tap(find.text('Shelf'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('setup-send')));
      for (var i = 0; i < 20 && r.step != SetupStep.done; i++) {
        await settle();
      }
      expect(find.text('TV is set up:'), findsOneWidget);
      expect(find.text('Den: Signed in'), findsOneWidget);
      expect(r.results.every((x) => x.ok), isTrue);
      await tester.pumpWidget(const SizedBox()); // closes the sender
      sender = SetupSender(servers: pc.servers, jellyfin: null, deviceName: 'PC'); // (for tearDown)
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2200))); // the line's last timer
      await tester.pump(const Duration(seconds: 3));
    });

    test('said to be different: nothing is sent, and the other says it was stopped', () async {
      await signedIn();
      await meet();
      final s = sender;
      sender = SetupSender(servers: pc.servers, jellyfin: null, deviceName: 'PC'); // (for tearDown)
      s.dispose();
      await until(() => receiver.step == SetupStep.problem);
      expect(receiver.problem, contains('stopped on the other device'));
      expect(tv.servers.all, isEmpty);
      expect(net.log.where((l) => l.contains('Quick') || l.contains('login')), isEmpty);
    });

    test('the new device going away: Audiobookshelf sign-ins made for it are ended', () async {
      await signedIn();
      await meet();
      await sender.digitsMatch();
      final sending = sender.send(sender.signIns);
      await until(() => receiver.step == SetupStep.working);
      final r = receiver;
      receiver = SetupReceiver(servers: tv.servers, jellyfin: null, books: null, storage: tv.storage, deviceName: 'TV');
      r.dispose();
      await sending;
      expect(sender.step, SetupStep.problem);
      await until(() => net.absTokens.isEmpty, 'a sign-in was left behind');
      expect(tv.servers.all, isEmpty);
    });
  });
}

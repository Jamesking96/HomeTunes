// Setting up a new device from one that's already signed in (0.2.36, docs: 28_FASTER_SIGN_IN_PLAN,
// step 2). [SetupSender] is the signed-in device, [SetupReceiver] the new one; services/setup_link.dart
// is the encrypted line between them, and nothing is sent until the person has said the digits match.
//
// What goes over, in order:
//   offer     the servers and people ticked, and how each person signs in to each server
//   codes     for Jellyfin, the new device's own Quick Connect codes
//   approved  the signed-in device approved them, so each sign-in is the new device's own
//   done      how each one went, then end
//
// Passwords: Jellyfin's never goes. Audiobookshelf's doesn't either (the user, 27 Dec 2026): the
// signed-in device signs in once more with it and hands over that sign-in, which runs out if the
// new device isn't used for a long time (it's told so). A Subsonic server has nothing but the
// password, so that is sent, over the encrypted line.
//
// People: matched by name, or made with their name, colour, icon and PIN (so a profile that asks
// for one here asks there too).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/abs_client.dart';
import '../services/server_probe.dart' show candidateUrls;
import '../services/setup_link.dart';
import '../services/storage.dart';
import '../services/subsonic_client.dart' show ServerConfig, isPlainHttpToInternet;
import 'jellyfin_code_sign_in.dart';
import 'library_model.dart';
import 'profiles_model.dart';
import 'server_books.dart';
import 'server_videos.dart';
import 'servers_model.dart';

/// Shown wherever an Audiobookshelf server is set up this way (the user, 27 Dec 2026).
const absSetupWarning = 'Audiobookshelf: the new device gets a sign-in of its own, not your password. '
    'If HomeTunes isn\'t opened on it for about a month, it may need setting up again.';

/// How one sign-in went.
typedef SetupResult = ({String what, bool ok, String text});

enum SetupStep {
  /// Looking for the other device, or waiting for it.
  waiting,

  /// Both show the digits.
  comparing,

  /// (The signed-in device) what to send is being ticked.
  choosing,

  /// Signing in.
  working,

  /// Finished: the results say how each went.
  done,

  /// Stopped: the problem says why.
  problem,
}

/// One person's sign-in to one server, as it could be sent.
class SetupSignIn {
  const SetupSignIn({required this.server, required this.serverKey, required this.mine, this.person, this.password = '', this.cannot});
  final ServerEntry server;

  /// Which server it is, whoever's sign-in.
  final String serverKey;

  /// The person added this server just for themselves.
  final bool mine;

  /// Whose it is; null for everyone's (the main music server, or with profiles off).
  final Profile? person;
  final String password;

  /// Why it can't be sent, or null.
  final String? cannot;

  String get what => person == null ? server.name : '${server.name} · ${person!.name}';
}

bool _sameAddress(String a, String b) {
  String plain(String u) => u.trim().toLowerCase().replaceFirst(RegExp(r'/+$'), '');
  return plain(a) == plain(b);
}

/// [url] as another device can use it: "localhost" means a different thing there.
String addressForOthers(String url, String myAddress) {
  final u = Uri.tryParse(url.contains('://') ? url.trim() : 'http://${url.trim()}');
  if (u == null || !(u.host == 'localhost' || u.host == '::1' || u.host.startsWith('127.'))) return url.trim();
  return u.replace(host: myAddress).toString();
}

// ---------------------------------------------------------------------------
// The signed-in device
// ---------------------------------------------------------------------------

class SetupSender extends ChangeNotifier {
  SetupSender({required this.servers, required this.jellyfin, this.profiles, required this.deviceName, this.makeHttp, this.port = setupPort});
  final ServersModel servers;
  final ServerVideosModel? jellyfin;
  final ProfilesModel? profiles;
  final String deviceName;
  final http.Client Function()? makeHttp;
  final int port;

  SetupStep step = SetupStep.waiting;
  List<WaitingDevice> found = [];
  String? problem;
  List<SetupSignIn> signIns = [];
  List<SetupResult> results = [];
  bool connecting = false;

  SetupLink? _link;
  SetupFinder? _finder;
  bool _disposed = false;

  String? get peerName => _link?.peerName;
  String? get digits => _link?.digits;

  /// Looks for devices waiting to be set up.
  void look() {
    _finder?.close();
    found = [];
    problem = null;
    step = SetupStep.waiting;
    _finder = SetupFinder((f) {
      found = f;
      _tell();
    })..start().ignore();
    _tell();
  }

  /// Connects to [device]; both then show the digits.
  Future<void> connect(WaitingDevice device) async {
    if (connecting) return;
    connecting = true;
    _tell();
    try {
      final socket = await Socket.connect(device.address, port, timeout: const Duration(seconds: 10));
      final link = await SetupLink.meet(socket, name: deviceName, connecting: true);
      if (_disposed) return link.close();
      _link = link;
      _finder?.close();
      step = SetupStep.comparing;
    } on SetupException catch (e) {
      _fail(e.message);
    } catch (_) {
      _fail('Couldn\'t connect to ${device.name}. Check both are on the same home network.');
    }
    connecting = false;
    _tell();
  }

  /// The person said the digits match: what could be sent is listed.
  Future<void> digitsMatch() async {
    if (step != SetupStep.comparing) return;
    signIns = await gather();
    if (_disposed) return;
    step = SetupStep.choosing;
    _tell();
  }

  /// Every sign-in on this device.
  Future<List<SetupSignIn>> gather() async {
    final out = <SetupSignIn>[];
    Future<void> add(ServerEntry s, {required bool mine, Profile? person}) async {
      if (s.username.trim().isEmpty || s.type.playsNow.isEmpty) return;
      final password = s.type == ServerType.jellyfin ? '' : await servers.passwordOf(s);
      out.add(SetupSignIn(
        server: s,
        serverKey: '${s.type.name}|${s.url.trim().toLowerCase()}${mine ? '|${person?.id}' : ''}',
        mine: mine,
        person: person,
        password: password,
        cannot: s.type != ServerType.jellyfin && password.isEmpty
            ? 'This device doesn\'t have its password. Do this from a device where the password was typed in.'
            : null,
      ));
    }

    final main = servers.main;
    if (main != null) await add(main, mine: false);
    final p = profiles;
    if (p == null || !p.on) {
      for (final s in servers.all) {
        if (!s.isMain) await add(s, mine: false);
      }
      return out;
    }
    for (final person in p.profiles) {
      final list = person.id == p.currentId
          ? [for (final s in servers.all) if (!s.isMain) (server: s, mine: servers.isMine(s))]
          : await servers.signInsOf(p.data.forProfile(person.id));
      for (final x in list) {
        await add(x.server, mine: x.mine, person: person);
      }
    }
    return out;
  }

  /// Sends [chosen] and follows how the new device gets on.
  Future<void> send(List<SetupSignIn> chosen) async {
    final link = _link;
    if (link == null || step != SetupStep.choosing) return;
    step = SetupStep.working;
    results = [];
    _tell();
    // Audiobookshelf sign-ins made for the new device, ended again if it doesn't take them.
    final made = <int, (AbsClient, String)>{};
    try {
      final items = <Map<String, Object?>>[];
      final sent = <int, SetupSignIn>{};
      for (final (i, s) in chosen.indexed) {
        if (s.cannot != null) continue;
        final item = <String, Object?>{
          'i': i,
          'type': s.server.type.name,
          'name': s.server.name,
          'url': addressForOthers(s.server.url, link.localAddress),
          'uses': [for (final k in s.server.uses) k.name],
          'user': s.server.username,
          if (s.mine) 'mine': true,
          if (s.server.isMain) 'main': true,
          if (s.person != null) 'person': s.person!.id,
        };
        if (s.server.type == ServerType.audiobookshelf) {
          try {
            final (client, r) = await _absSignIn(s);
            made[i] = (client, r.refreshToken!);
            item['refresh'] = r.refreshToken;
          } on AbsException catch (e) {
            results = [...results, (what: s.what, ok: false, text: e.message)];
            _tell();
            continue;
          }
        } else if (s.server.type == ServerType.subsonic) {
          item['password'] = s.password;
        }
        items.add(item);
        sent[i] = s;
      }
      final p = profiles;
      await link.send({
        'type': 'offer',
        'people': [
          if (p != null)
            for (final x in p.profiles)
              if (sent.values.any((s) => s.person?.id == x.id))
                {'id': x.id, 'name': x.name, 'colour': x.toJson()['colour'], 'icon': x.icon, 'pin': ?x.pin, if (x.id == p.currentId) 'here': true},
        ],
        'items': items,
      });
      final codes = await link.next(const {'codes'});
      final approved = <Map<String, Object?>>[];
      for (final c in _list(codes['codes'])) {
        final s = sent[c['i']];
        if (s == null || s.server.type != ServerType.jellyfin || c['code'] is! String) continue;
        final why = await _approve(s, c['code'] as String);
        approved.add({'i': c['i'], 'error': ?why});
      }
      await link.send({'type': 'approved', 'approved': approved});
      while (true) {
        final m = await link.next(const {'done', 'end'});
        if (m['type'] == 'end') break;
        final s = sent[m['i']];
        if (s == null) continue;
        if (m['ok'] == true) made.remove(m['i'])?.$1.close();
        results = [...results, (what: s.what, ok: m['ok'] == true, text: '${m['text'] ?? ''}')];
        _tell();
      }
      step = SetupStep.done;
    } on SetupException catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail('Something went wrong while sending. Try again.');
    } finally {
      for (final (client, refresh) in made.values) {
        unawaited(client.signOut(refresh).whenComplete(client.close));
      }
      link.close();
      _tell();
    }
  }

  Future<(AbsClient, AbsSignIn)> _absSignIn(SetupSignIn s) async {
    AbsException? last;
    for (final base in candidateUrls(s.server.url)) {
      if (isPlainHttpToInternet(base)) continue;
      final c = AbsClient(baseUrl: base, httpClient: makeHttp?.call());
      try {
        final r = await c.signIn(s.server.username.trim(), s.password);
        if (r.refreshToken == null) {
          throw const AbsException('This Audiobookshelf server is too old for this. Type the password on the new device.', fromServer: true);
        }
        return (c, r);
      } on AbsException catch (e) {
        c.close();
        last = e;
        if (e.fromServer) break;
      }
    }
    throw last ?? const AbsException('HomeTunes won\'t send your password over plain http to an address on the internet.');
  }

  /// Approves the new device's code as [s]'s user. Null when it worked, else why not.
  Future<String?> _approve(SetupSignIn s, String code) async {
    final model = jellyfin;
    if (model == null || !RegExp(r'^\d{6}$').hasMatch(code)) return 'The code wasn\'t right.';
    final p = profiles;
    if (s.person == null || p == null || s.person!.id == p.currentId) return model.approveCode(s.server, code);
    return model.approveCodeAs(p.data.forProfile(s.person!.id), s.server, code);
  }

  void _fail(String why) {
    if (_disposed) return;
    problem = why;
    step = SetupStep.problem;
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _finder?.close();
    final link = _link;
    if (link != null && step != SetupStep.done) {
      // So the other screen says why.
      unawaited(link.send({'type': 'stop'}).then((_) {}, onError: (_) {}).whenComplete(link.close));
    } else {
      link?.close();
    }
    super.dispose();
  }
}

List<Map<String, dynamic>> _list(Object? v) => [
      for (final x in (v is List ? v.take(200) : const []))
        if (x is Map<String, dynamic>) x,
    ];

// ---------------------------------------------------------------------------
// The new device
// ---------------------------------------------------------------------------

/// Where a person's things are kept on this device.
class _Person {
  const _Person(this.profile, this.storage, {required this.active});
  final Profile? profile;
  final Storage storage;

  /// Their things are the ones the models are using now.
  final bool active;
}

class SetupReceiver extends ChangeNotifier {
  SetupReceiver({
    required this.servers,
    required this.jellyfin,
    required this.books,
    this.profiles,
    required this.storage,
    required this.deviceName,
    this.port = setupPort,
    this.codeEvery = const Duration(seconds: 1),
  });
  final ServersModel servers;
  final ServerVideosModel? jellyfin;
  final ServerBooksModel? books;
  final ProfilesModel? profiles;

  /// The data folder.
  final Storage storage;
  final String deviceName;
  final int port;
  final Duration codeEvery;

  SetupStep step = SetupStep.waiting;
  String? problem;
  List<SetupResult> results = [];

  /// An Audiobookshelf server came: the page says what [absSetupWarning] says.
  bool tookAbs = false;

  /// The people who came are ready, and profiles are still off here: [finish] switches them on.
  bool turnsProfilesOn = false;

  SetupBeacon? _beacon;
  SetupLink? _link;
  bool _busy = false, _disposed = false;
  Completer<void> _confirmed = Completer();
  final _codes = <JellyfinCodeSignIn>[];

  String? get peerName => _link?.peerName;
  String? get digits => _link?.digits;

  /// The person has said here that the digits match. Asked on both devices: otherwise anything on
  /// the network that connected first could set this one up its own way.
  bool get confirmed => _confirmed.isCompleted;

  void digitsMatch() {
    if (step != SetupStep.comparing || confirmed) return;
    _confirmed.complete();
    _tell();
  }

  /// The port being listened on (tests).
  int? get listeningOn => _beacon?.port;

  /// This screen gives up by itself after this long with nothing happening.
  static const giveUpAfter = Duration(minutes: 10);
  Timer? _giveUp;

  Future<void> start() async {
    problem = null;
    results = [];
    step = SetupStep.waiting;
    _tell();
    try {
      final b = await SetupBeacon.open(name: deviceName, port: port, onSocket: (s) => unawaited(_met(s)));
      if (_disposed) return b.close();
      _beacon = b;
      _giveUp = Timer(giveUpAfter, () {
        if (step == SetupStep.waiting) _fail('Nothing connected. Try again when the other device is ready.');
        _tell();
      });
    } on SetupException catch (e) {
      _fail(e.message);
      _tell();
    }
  }

  Future<void> _met(Socket socket) async {
    // One at a time: anyone else is turned away.
    if (_busy || _disposed || step != SetupStep.waiting) return socket.destroy();
    _busy = true;
    SetupLink? link;
    try {
      link = await SetupLink.meet(socket, name: deviceName, connecting: false);
      if (_disposed) return link.close();
      _link = link;
      _confirmed = Completer();
      step = SetupStep.comparing;
      _tell();
      final offer = await link.next(const {'offer'}, wait: giveUpAfter);
      await _confirmed.future;
      // Nobody else is let in from here.
      _beacon?.close();
      _beacon = null;
      step = SetupStep.working;
      _tell();
      await _take(link, offer);
      step = SetupStep.done;
    } on SetupException catch (e) {
      // A connection that never got going doesn't end the waiting.
      if (_link != null) _fail(e.message);
    } catch (e) {
      debugPrint('HomeTunes: setting up from another device failed: ${e.runtimeType}');
      _fail('Something went wrong while setting up. Try again.');
    } finally {
      link?.close();
      _busy = false;
      _tell();
    }
  }

  Future<void> _take(SetupLink link, Map<String, dynamic> offer) async {
    final items = _list(offer['items']);
    final people = await _people(_list(offer['people']));
    final here = people[null]!;
    _Person who(Map<String, dynamic> item) => people[item['person']] ?? here;

    // 1. Jellyfin: this device's own codes, approved by the other one.
    final asked = <int, JellyfinCodeSignIn>{};
    final model = jellyfin;
    await Future.wait([
      for (final (n, item) in items.indexed)
        if (item['type'] == ServerType.jellyfin.name && item['url'] is String && model != null)
          () async {
            final person = who(item);
            final id = person.active ? null : await ServerVideosModel.deviceIdIn(person.storage);
            final q = JellyfinCodeSignIn(
                urls: candidateUrls(item['url'] as String), makeClient: (b) => model.newClient(b, deviceId: id), every: codeEvery);
            _codes.add(q);
            asked[n] = q;
            await q.start();
          }(),
    ]);
    await link.send({
      'type': 'codes',
      'codes': [
        for (final e in asked.entries)
          if (e.value.code != null) {'i': items[e.key]['i'], 'code': e.value.code},
      ],
    });
    final approved = {for (final a in _list((await link.next(const {'approved'}))['approved'])) a['i']: a};

    // 2. Each sign-in is kept as it arrives. The main music server is last: it's read at once.
    // Whoever is using this device comes first, so a server they share is added with their sign-in.
    int turn(int n) => (items[n]['type'] == ServerType.subsonic.name ? 2 : 0) + (who(items[n]).active ? 0 : 1);
    final order = [for (var n = 0; n < items.length; n++) n]..sort((a, b) => turn(a) != turn(b) ? turn(a) - turn(b) : a - b);
    for (final n in order) {
      if (_disposed) return;
      final item = items[n];
      String? why;
      try {
        final no = approved[item['i']]?['error'];
        why = no is String ? no : await _keep(item, who(item), asked[n]);
      } catch (e) {
        debugPrint('HomeTunes: a server could not be set up: ${e.runtimeType}');
        why = 'It couldn\'t be saved on this device.';
      }
      final person = who(item).profile;
      results = [
        ...results,
        (what: '${tidyDeviceName(item['name'])}${item['person'] == null || person == null ? '' : ' · ${person.name}'}', ok: why == null, text: why ?? 'Signed in'),
      ];
      _tell();
      await link.send({'type': 'done', 'i': item['i'], 'ok': why == null, 'text': why ?? 'Signed in'});
    }
    await link.send({'type': 'end'});
  }

  /// The people sent, by their id on the other device; null: whoever is using this one.
  Future<Map<String?, _Person>> _people(List<Map<String, dynamic>> sent) async {
    final p = profiles;
    final now = _Person(p?.current, p?.session.storage ?? storage, active: true);
    final out = <String?, _Person>{null: now};
    if (p == null || sent.isEmpty) return out;
    Future<void> pin(Profile x, Map<String, dynamic> j) async {
      // Only for a profile made now: one already here keeps what it has.
      if (j['pin'] is String) await p.takeEntry(x.id, {...x.toJson(), 'pin': j['pin']}, merge: true);
    }

    int colour(Map<String, dynamic> j) => Profile.fromJson({...j, 'id': 'p1'})!.colour;
    String icon(Map<String, dynamic> j) => Profile.fromJson({...j, 'id': 'p1'})!.icon;
    var here = p.current;
    if (!p.on) {
      // With profiles off, this device's things become the first person's (the one using the
      // other device, if they were sent), once [finish] switches profiles on.
      turnsProfilesOn = true;
      if (p.byId(p.last) == null) {
        final first = sent.firstWhere((j) => j['here'] == true, orElse: () => sent.first);
        here = await p.keepHereAs(name: tidyDeviceName(first['name']), colour: colour(first), icon: icon(first));
        await pin(here, first);
      } else {
        here = p.byId(p.last);
      }
    }
    for (final j in sent) {
      if (j['id'] is! String) continue;
      var x = p.byName(tidyDeviceName(j['name']));
      if (x == null) {
        x = await p.add(name: tidyDeviceName(j['name']), colour: colour(j), icon: icon(j));
        await pin(x, j);
      }
      out[j['id'] as String] = x.id == here?.id ? _Person(x, now.storage, active: true) : _Person(x, p.data.forProfile(x.id), active: false);
    }
    return out;
  }

  /// Keeps one sign-in. Null when it worked, else why not.
  Future<String?> _keep(Map<String, dynamic> item, _Person person, JellyfinCodeSignIn? code) async {
    final type = ServerType.byName(item['type']);
    final url = item['url'], user = item['user'];
    if (type == null || url is! String || user is! String || candidateUrls(url).isEmpty || user.trim().isEmpty) return 'It wasn\'t sent properly.';
    final name = tidyDeviceName(item['name']);
    final uses = {
      for (final k in (item['uses'] is List ? item['uses'] as List : const []))
        if (MediaKind.values.asNameMap()[k] case final kind? when type.can.contains(kind)) kind,
    };
    switch (type) {
      case ServerType.jellyfin:
        final model = jellyfin;
        if (model == null || code == null) return 'Jellyfin isn\'t available on this device.';
        final r = await _approvedCode(code);
        if (r == null) return code.problem ?? 'The sign-in wasn\'t approved.';
        if (_disposed) return 'It was stopped.';
        await _place(item, person, type: type, name: name, url: url, user: r.username, uses: uses,
            hold: (at) => model.holdCode(at, r),
            begin: (s) => model.finishCode(s),
            put: (id, at) => ServerVideosModel.putSignIn(person.storage, servers.secrets, id: id, url: at, result: r));
        return null;
      case ServerType.audiobookshelf:
        final model = books, refresh = item['refresh'];
        if (model == null || refresh is! String || refresh.isEmpty) return 'It wasn\'t sent properly.';
        tookAbs = true;
        final base = await model.baseThatAnswers(url);
        if (base == null) return 'This device couldn\'t reach $url.';
        if (_disposed) return 'It was stopped.';
        await _place(item, person, type: type, name: name, url: url, user: user, uses: uses,
            hold: (at) => model.holdSignIn(at, user, base: base, refresh: refresh),
            begin: (s) => model.sync(s),
            put: (id, at) => ServerBooksModel.putSignIn(person.storage, servers.secrets, id: id, url: at, username: user, base: base, refresh: refresh));
        return null;
      case ServerType.subsonic:
        final password = item['password'];
        if (password is! String || password.isEmpty) return 'It wasn\'t sent properly.';
        final main = servers.main;
        if (item['main'] == true && (main == null || _sameAddress(main.url, url))) {
          // It answers once it's signed in and read, which can take a while.
          final why = await servers.library
              .connectServer(ServerConfig(url: url, username: user, password: password))
              .timeout(const Duration(seconds: 60), onTimeout: () => null);
          if (why == null) await servers.renameMain(name);
          return why;
        }
        if (!servers.all.any((s) => s.type == type && _sameAddress(s.url, url) && s.username == user)) {
          await servers.add(type: type, name: name, url: url, username: user, password: password, uses: uses);
        }
        return null;
      default:
        return 'HomeTunes can\'t play from ${type.label} yet.';
    }
  }

  /// Puts a sign-in where [person]'s are kept: through the models for whoever is using HomeTunes,
  /// or into their profile's files for someone else.
  Future<void> _place(
    Map<String, dynamic> item,
    _Person person, {
    required ServerType type,
    required String name,
    required String url,
    required String user,
    required Set<MediaKind> uses,
    required void Function(String url) hold,
    required Future<void> Function(ServerEntry) begin,
    required Future<void> Function(String id, String url) put,
  }) async {
    bool same(ServerEntry s) => s.type == type && _sameAddress(s.url, url);
    if (person.active) {
      final old = servers.all.where(same).firstOrNull;
      hold(old?.url ?? url);
      final ServerEntry now;
      if (old == null) {
        now = await servers.add(type: type, name: name, url: url, username: user, uses: uses, justForMe: item['mine'] == true);
      } else {
        await servers.update(old.copyWith(username: user), password: '');
        now = servers.byId(old.id)!;
      }
      unawaited(begin(now).catchError((_) {})); // reading it goes on by itself
      return;
    }
    if (item['mine'] == true) {
      final s = await servers.putOwn(person.storage, type: type, name: name, url: url, username: user, uses: uses);
      return put(s.id, s.url);
    }
    final s = servers.deviceServers.where(same).firstOrNull ?? await servers.add(type: type, name: name, url: url, uses: uses);
    await servers.putSignIn(person.storage, s.id, user);
    await put(s.id, s.url);
  }

  /// The sign-in for a code the other device said it approved.
  Future<JellyfinCodeResult?> _approvedCode(JellyfinCodeSignIn code) async {
    if (code.step != CodeStep.waiting) return code.result;
    final done = Completer<void>();
    void look() {
      if (code.step != CodeStep.waiting && !done.isCompleted) done.complete();
    }

    code.addListener(look);
    look();
    await done.future.timeout(const Duration(seconds: 25), onTimeout: () {});
    code.removeListener(look);
    return code.result;
  }

  /// Switches profiles on, when people came and they were off. Every screen starts afresh then, so
  /// it waits until the results have been seen (Done, or leaving the screen).
  Future<void> finish() async {
    if (!turnsProfilesOn || !results.any((r) => r.ok)) return;
    turnsProfilesOn = false;
    await profiles?.turnOn();
  }

  void _fail(String why) {
    if (_disposed) return;
    problem = why;
    step = SetupStep.problem;
    _beacon?.close();
    _beacon = null;
  }

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _giveUp?.cancel();
    _beacon?.close();
    final link = _link;
    if (link != null && step != SetupStep.done && step != SetupStep.problem) {
      unawaited(link.send({'type': 'stop'}).then((_) {}, onError: (_) {}).whenComplete(link.close));
    } else {
      link?.close();
    }
    for (final c in _codes) {
      c.dispose();
    }
    super.dispose();
  }
}

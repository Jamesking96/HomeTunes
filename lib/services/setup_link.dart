// Two HomeTunes devices on the same home network talking to each other, to set a new one up from
// one that's already signed in (0.2.36, docs: 28_FASTER_SIGN_IN_PLAN, step 2). This file is the
// line between them: finding each other, and an encrypted link. What's said over it is in
// state/device_setup.dart.
//
// The new device listens (only while its Set up screen is open) and the signed-in one connects:
//   1. The signed-in device asks the home network "HomeTunes setup?" on UDP [setupPort]; a waiting
//      device answers with its name.
//   2. It connects over TCP. Both make a key for this one time (X25519) and a random number. The
//      side that connects first sends only a fingerprint (SHA-256) of its own, then sees the other's,
//      then shows its own: so neither side, nor anyone in between, can pick theirs to suit.
//   3. From what was agreed, both work out the same six digits (HKDF-SHA256 over everything that was
//      said). Someone sitting in between would make two different agreements, and the digits on the
//      two screens would differ (one chance in a million to match). The person checks they match
//      before anything is sent.
//   4. Everything after that is encrypted and checked (ChaCha20-Poly1305, a key each way, a counter
//      as the nonce), so nothing can be read, changed, repeated or left out.
// Only addresses on a home network are answered or connected to.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Where a device waiting to be set up listens (UDP to be found, TCP to talk).
const setupPort = 47359;
const _question = 'HomeTunes setup? 1';
const _app = 'hometunes-setup-1';

/// Something went wrong between the devices; [message] is a sentence for the user.
class SetupException implements Exception {
  const SetupException(this.message);
  final String message;
  @override
  String toString() => message;
}

const _lost = SetupException('The other device stopped answering.');
const _odd = SetupException('The other device sent something HomeTunes couldn\'t read. Check both have the same version.');

/// An address on a home network (or this device itself), not the internet or a VPN's shared range.
bool isHomeAddress(InternetAddress a) {
  if (a.isLoopback) return true;
  if (a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
}

/// A device's name as it may be shown: one line, not too long.
String tidyDeviceName(Object? name) {
  final n = (name is String ? name : '').replaceAll(RegExp(r'[\x00-\x1f\x7f\s]+'), ' ').trim();
  return n.isEmpty ? 'HomeTunes device' : (n.length > 40 ? '${n.substring(0, 40)}…' : n);
}

final _random = Random.secure();
Uint8List _randomBytes(int n) => Uint8List.fromList([for (var i = 0; i < n; i++) _random.nextInt(256)]);

/// The messages on a socket, each with its length in front.
class _Frames {
  _Frames(this.socket) {
    _sub = socket.listen(_add, onError: (_) => _end(), onDone: _end, cancelOnError: true);
    // A write that fails (the other side went) shows as the reading end closing.
    unawaited(socket.done.then((_) {}, onError: (_) => _end()));
  }
  final Socket socket;
  late final StreamSubscription<Uint8List> _sub;

  /// Bigger than anything either side sends; more means it isn't HomeTunes.
  static const maxFrame = 256 * 1024;
  static const _maxWaiting = 64;

  final _bytes = BytesBuilder();
  final _ready = Queue<Uint8List>();
  Completer<Uint8List>? _want;
  bool _ended = false;

  void _add(Uint8List data) {
    _bytes.add(data);
    var all = _bytes.takeBytes();
    while (all.length >= 4) {
      final n = ByteData.sublistView(all).getUint32(0);
      if (n > maxFrame || _ready.length > _maxWaiting) return close();
      if (all.length < 4 + n) break;
      final frame = Uint8List.sublistView(all, 4, 4 + n);
      final want = _want;
      if (want != null) {
        _want = null;
        want.complete(frame);
      } else {
        _ready.add(frame);
      }
      all = Uint8List.sublistView(all, 4 + n);
    }
    _bytes.add(all);
  }

  void _end() {
    _ended = true;
    final want = _want;
    _want = null;
    want?.completeError(_lost);
  }

  void write(List<int> frame) {
    if (_ended) throw _lost;
    socket.add((ByteData(4)..setUint32(0, frame.length)).buffer.asUint8List());
    socket.add(frame);
  }

  Future<Uint8List> next(Duration wait) {
    if (_ready.isNotEmpty) return Future.value(_ready.removeFirst());
    if (_ended) return Future.error(_lost);
    final want = _want = Completer<Uint8List>();
    return want.future.timeout(wait, onTimeout: () {
      _want = null;
      throw _lost;
    });
  }

  /// Drops the connection.
  void close() {
    _end();
    unawaited(_sub.cancel());
    socket.destroy();
  }

  /// Lets what was written get there first, then goes.
  void finish() {
    if (_ended) return close();
    _end();
    unawaited(socket.close().then((_) {}, onError: (_) {}));
    Timer(const Duration(seconds: 2), close);
  }
}

/// An encrypted line to the other device. Nothing private goes over it until the person has seen
/// the same [digits] on both screens.
class SetupLink {
  SetupLink._(this._frames, this.peerName, this.digits, this._sendKey, this._readKey)
      : localAddress = _frames.socket.address.address;
  final _Frames _frames;
  final String peerName;

  /// Six digits, the same on both screens when nobody is in between.
  final String digits;

  /// This device's address as the other one reaches it.
  final String localAddress;
  final SecretKey _sendKey, _readKey;
  int _sent = 0, _read = 0;
  Future<void> _sending = Future.value();
  static final _cipher = Chacha20.poly1305Aead();

  static List<int> _nonce(int n) => (ByteData(12)..setUint64(4, n)).buffer.asUint8List();

  Future<void> send(Map<String, Object?> message) => _sending = _sending.then((_) async {
        final box = await _cipher.encrypt(utf8.encode(jsonEncode(message)), secretKey: _sendKey, nonce: _nonce(_sent++));
        _frames.write([...box.cipherText, ...box.mac.bytes]);
      });

  /// The next message, which must be of [type] (one of them).
  Future<Map<String, dynamic>> next(Set<String> type, {Duration wait = const Duration(minutes: 3)}) async {
    final frame = await _frames.next(wait);
    try {
      final at = frame.length - 16;
      final clear = await _cipher.decrypt(
        SecretBox(frame.sublist(0, at), nonce: _nonce(_read++), mac: Mac(frame.sublist(at))),
        secretKey: _readKey,
      );
      final j = jsonDecode(utf8.decode(clear));
      if (j is Map<String, dynamic>) {
        if (type.contains(j['type'])) return j;
        if (j['type'] == 'stop') throw const SetupException('It was stopped on the other device.');
      }
    } on SetupException {
      close();
      rethrow;
    } catch (_) {}
    close();
    throw _odd;
  }

  /// Goes once everything sent so far is on its way.
  void close() => unawaited(_sending.then((_) => _frames.finish(), onError: (_) => _frames.close()));

  /// Agrees a key with the device at the other end of [socket]. [connecting]: this side made the
  /// connection (the signed-in device).
  static Future<SetupLink> meet(Socket socket, {required String name, required bool connecting}) async {
    const wait = Duration(seconds: 15);
    final frames = _Frames(socket);
    Future<Map<String, dynamic>> read() async {
      final j = jsonDecode(utf8.decode(await frames.next(wait)));
      if (j is! Map<String, dynamic> || j['app'] != _app) throw _odd;
      return j;
    }

    void write(Map<String, Object?> j) => frames.write(utf8.encode(jsonEncode({'app': _app, ...j})));
    List<int> bytes(Object? v) {
      final b = v is String ? base64Decode(v) : const <int>[];
      if (b.length != 32) throw _odd;
      return b;
    }

    try {
      final pair = await X25519().newKeyPair();
      final mine = (await pair.extractPublicKey()).bytes, myNumber = _randomBytes(32);
      final List<int> theirs, theirNumber;
      final String peer;
      if (connecting) {
        write({'name': name, 'seal': base64Encode((await Sha256().hash([...mine, ...myNumber])).bytes)});
        final j = await read();
        peer = tidyDeviceName(j['name']);
        theirs = bytes(j['key']);
        theirNumber = bytes(j['number']);
        write({'key': base64Encode(mine), 'number': base64Encode(myNumber)});
      } else {
        final hello = await read();
        peer = tidyDeviceName(hello['name']);
        final seal = bytes(hello['seal']);
        write({'name': name, 'key': base64Encode(mine), 'number': base64Encode(myNumber)});
        final j = await read();
        theirs = bytes(j['key']);
        theirNumber = bytes(j['number']);
        final check = (await Sha256().hash([...theirs, ...theirNumber])).bytes;
        var same = 0;
        for (var i = 0; i < 32; i++) {
          same |= check[i] ^ seal[i];
        }
        if (same != 0) throw _odd;
      }
      final shared = await X25519().sharedSecretKey(keyPair: pair, remotePublicKey: SimplePublicKey(theirs, type: KeyPairType.x25519));
      // A key that gives everyone the same (all zeros) secret isn't a real one.
      if ((await shared.extractBytes()).every((b) => b == 0)) throw _odd;
      // Everything both sides said, in the same order on both. (Fixed lengths first, names last.)
      final said = connecting
          ? [...mine, ...myNumber, ...theirs, ...theirNumber]
          : [...theirs, ...theirNumber, ...mine, ...myNumber];
      final names = connecting ? [tidyDeviceName(name), peer] : [peer, tidyDeviceName(name)];
      final salt = (await Sha256().hash([...utf8.encode(_app), ...said, ...utf8.encode(jsonEncode(names))])).bytes;
      Future<List<int>> derive(String what) async =>
          (await Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(secretKey: shared, nonce: salt, info: utf8.encode(what))).extractBytes();
      final there = SecretKey(await derive('connecting to waiting')), back = SecretKey(await derive('waiting to connecting'));
      final d = ByteData.sublistView(Uint8List.fromList(await derive('digits')));
      final digits = (((d.getUint32(0) & 0x1fffff) * 0x100000000 + d.getUint32(4)) % 1000000).toString().padLeft(6, '0');
      return SetupLink._(frames, peer, digits, connecting ? there : back, connecting ? back : there);
    } on SetupException {
      frames.close();
      rethrow;
    } catch (_) {
      frames.close();
      throw _odd;
    }
  }
}

/// This device waiting to be found and connected to. Closed as soon as its screen is.
class SetupBeacon {
  SetupBeacon._(this._server, this._udp);
  final ServerSocket _server;
  final RawDatagramSocket? _udp;

  int get port => _server.port;

  /// [onSocket] is given each connection from the home network. [port] 0 is for tests.
  static Future<SetupBeacon> open({required String name, required void Function(Socket) onSocket, int port = setupPort}) async {
    final ServerSocket server;
    try {
      server = await ServerSocket.bind(InternetAddress.anyIPv4, port);
    } catch (_) {
      throw const SetupException('HomeTunes couldn\'t wait for another device. Close any other copy of HomeTunes and try again.');
    }
    server.listen((s) => isHomeAddress(s.remoteAddress) ? onSocket(s) : s.destroy(), onError: (_) {});
    RawDatagramSocket? udp;
    try {
      final u = udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, server.port);
      final answer = utf8.encode(jsonEncode({'app': _app, 'id': base64Encode(_randomBytes(9)), 'name': name}));
      u.listen((event) {
        if (event != RawSocketEvent.read) return;
        final d = u.receive();
        if (d == null || !isHomeAddress(d.address) || utf8.decode(d.data, allowMalformed: true) != _question) return;
        try {
          u.send(answer, d.address, d.port);
        } catch (_) {}
      }, onError: (_) {});
    } catch (_) {
      server.close().ignore();
      throw const SetupException('HomeTunes couldn\'t be seen on this network. Try again.');
    }
    return SetupBeacon._(server, udp);
  }

  void close() {
    _udp?.close();
    _server.close().ignore();
  }
}

/// A device waiting to be set up.
typedef WaitingDevice = ({String id, String name, InternetAddress address});

/// Looks for devices waiting to be set up, until closed.
class SetupFinder {
  SetupFinder(this.onFound);
  final void Function(List<WaitingDevice>) onFound;
  final _found = <String, WaitingDevice>{};
  final _sockets = <RawDatagramSocket>[];
  Timer? _again;
  bool _closed = false;
  int _round = 0;

  /// Network cards that aren't the home network.
  static final _vpn = RegExp(r'vpn|tun|tap|wg|wireguard|tailscale|zerotier|docker|vethernet|wsl|virtual', caseSensitive: false);

  static WaitingDevice? readAnswer(List<int> data, InternetAddress from) {
    if (data.length > 1024 || !isHomeAddress(from)) return null;
    try {
      final j = jsonDecode(utf8.decode(data));
      if (j is! Map || j['app'] != _app || j['id'] is! String) return null;
      return (id: j['id'] as String, name: tidyDeviceName(j['name']), address: from);
    } catch (_) {
      return null;
    }
  }

  Future<void> start() async {
    final cards = await NetworkInterface.list(type: InternetAddressType.IPv4).catchError((_) => <NetworkInterface>[]);
    for (final c in cards) {
      if (_vpn.hasMatch(c.name)) continue;
      for (final a in c.addresses.where(isHomeAddress)) {
        try {
          final s = await RawDatagramSocket.bind(a, 0);
          if (_closed) return s.close();
          s.broadcastEnabled = true;
          s.listen((event) {
            if (event != RawSocketEvent.read) return;
            final d = s.receive();
            final w = d == null ? null : readAnswer(d.data, d.address);
            if (w == null || _closed || _found[w.id] == w) return;
            _found[w.id] = w;
            onFound(_found.values.toList());
          }, onError: (_) {});
          _sockets.add(s);
        } catch (_) {}
      }
    }
    if (_closed) return;
    _ask();
    _again = Timer.periodic(const Duration(seconds: 2), (_) => _ask());
  }

  void _ask() {
    final words = utf8.encode(_question);
    // Phones and TVs often ignore messages sent to everyone, so every few rounds each address on
    // the home network is asked by itself.
    final each = _round++ % 4 == 0;
    for (final s in _sockets) {
      final b = s.address.rawAddress;
      final near = '${b[0]}.${b[1]}.${b[2]}';
      for (final to in ['255.255.255.255', '$near.255', if (each) for (var i = 1; i < 255; i++) '$near.$i']) {
        try {
          s.send(words, InternetAddress(to), setupPort);
        } catch (_) {}
      }
    }
  }

  void close() {
    _closed = true;
    _again?.cancel();
    for (final s in _sockets) {
      s.close();
    }
  }
}

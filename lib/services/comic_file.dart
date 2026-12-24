// Opens one comic for the reader (manga plan, step 2, 24 Dec 2026): a cbz or cbr file, on this
// device or still on the server, page by page.
//
// Everything happens in an isolate of its own, as unpacking a RAR page can take a tenth of a second
// and would hold up the screen. A comic on the server is fetched from start to end into a cache file
// while it's read; a page that hasn't arrived yet is asked for on its own (an HTTP range), so the
// first one shows without waiting for the lot. A server that won't send parts is waited for.
//
// The file's ending isn't trusted (some .cbr files are really zips): its first bytes say what it is.
// ZIP and RAR are read with koni_zip / koni_rar (MIT, plain Dart: the same on Windows and Android).
// The sign-in goes in the headers it's given, never in the address or an error.
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:koni_archive_core/io.dart';
import 'package:koni_rar/koni_rar.dart';
import 'package:koni_zip/koni_zip.dart';

import '../models/comic.dart' show compareNatural;

/// Why a comic couldn't be opened: a sentence for the user.
class ComicException implements Exception {
  const ComicException(this.message, {this.signedOut = false});
  final String message;

  /// The server didn't accept the sign-in: worth another go once signed in again.
  final bool signedOut;

  @override
  String toString() => message;
}

/// An open comic, as the reader sees it (a fake one in tests).
abstract class ComicPages {
  int get count;

  /// Its pages are long strips to scroll down through.
  bool get tall;

  /// A page's width and height in pixels, once known.
  ({int width, int height})? sizeOf(int page);

  /// Told when [sizeOf] knows more.
  Listenable get sizes;

  /// The picture file of [page] (0 is the first).
  Future<Uint8List> page(int page);

  /// Works out every page's size in the background (for two pages side by side).
  void measureAll();

  Future<void> close();
}

/// What an image file's first bytes say its size is; null for a kind not known here.
({int width, int height})? imageSize(Uint8List b) {
  if (b.length < 30) return null;
  final d = ByteData.sublistView(b);
  // PNG
  if (d.getUint32(0) == 0x89504E47) return (width: d.getUint32(16), height: d.getUint32(20));
  // GIF
  if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return (width: d.getUint16(6, Endian.little), height: d.getUint16(8, Endian.little));
  // BMP
  if (b[0] == 0x42 && b[1] == 0x4D) return (width: d.getInt32(18, Endian.little).abs(), height: d.getInt32(22, Endian.little).abs());
  // WebP: lossy, lossless, extended
  if (d.getUint32(0) == 0x52494646 && d.getUint32(8) == 0x57454250) {
    switch (b[15]) {
      case 0x20:
        return (width: d.getUint16(26, Endian.little) & 0x3FFF, height: d.getUint16(28, Endian.little) & 0x3FFF);
      case 0x4C:
        final v = d.getUint32(21, Endian.little);
        return (width: (v & 0x3FFF) + 1, height: ((v >> 14) & 0x3FFF) + 1);
      case 0x58:
        int three(int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16;
        return (width: three(24) + 1, height: three(27) + 1);
    }
    return null;
  }
  // JPEG: the first frame header
  if (b[0] == 0xFF && b[1] == 0xD8) {
    var i = 2;
    while (i + 9 < b.length) {
      if (b[i] != 0xFF) {
        i++;
        continue;
      }
      final m = b[i + 1];
      if (m == 0xFF) {
        i++;
      } else if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
        return (width: d.getUint16(i + 7), height: d.getUint16(i + 5));
      } else if (m == 0x01 || (m >= 0xD0 && m <= 0xD9)) {
        i += 2;
      } else {
        i += 2 + d.getUint16(i + 2);
      }
    }
  }
  return null;
}

/// A page this much taller than it's wide is part of a strip.
const stripRatio = 2.5;

class ComicFile implements ComicPages {
  ComicFile._(this._isolate, this._in, this._out);
  final Isolate _isolate;
  final ReceivePort _in;
  final SendPort _out;
  final _waiting = <int, Completer<Uint8List>>{};
  final _sizes = <int, ({int width, int height})>{};
  final _changed = _Changed();
  int _next = 0;
  bool _closed = false;

  @override
  late final int count;
  @override
  late final bool tall;

  @override
  Listenable get sizes => _changed;
  @override
  ({int width, int height})? sizeOf(int page) => _sizes[page];

  /// Opens the comic at [path] if it's there, else fetches it from [url] (with [headers]) into
  /// [path]. Throws [ComicException].
  static Future<ComicFile> open({required String path, Uri? url, Map<String, String> headers = const {}}) async {
    final port = ReceivePort();
    final isolate = await Isolate.spawn(_work, (port: port.sendPort, path: path, url: url?.toString(), headers: headers),
        onError: port.sendPort, debugName: 'comic');
    final ready = Completer<ComicFile>();
    ComicFile? file;
    void fail(ComicException e) {
      if (!ready.isCompleted) ready.completeError(e);
      file?._failAll(e);
    }

    port.listen((m) {
      switch (m) {
        case SendPort():
          file = ComicFile._(isolate, port, m);
        case ('ready', final int count, final bool tall):
          file!
            ..count = count
            ..tall = tall;
          ready.complete(file);
        case ('failed', final String message, final bool signedOut):
          fail(ComicException(message, signedOut: signedOut));
        case ('size', final int page, final int width, final int height):
          file?._size(page, (width: width, height: height));
        case ('page', final int id, final TransferableTypedData data):
          file?._waiting.remove(id)?.complete(data.materialize().asUint8List());
        case ('page-failed', final int id, final String message):
          file?._waiting.remove(id)?.completeError(ComicException(message));
        case List():
          // The isolate itself went wrong (onError).
          fail(const ComicException('This comic couldn\'t be opened.'));
      }
    });
    try {
      return await ready.future;
    } catch (_) {
      port.close();
      isolate.kill();
      rethrow;
    }
  }

  void _size(int page, ({int width, int height}) s) {
    if (_sizes[page] != null) return;
    _sizes[page] = s;
    _changed.tell();
  }

  void _failAll(ComicException e) {
    for (final c in _waiting.values) {
      c.completeError(e);
    }
    _waiting.clear();
  }

  @override
  Future<Uint8List> page(int page) {
    if (_closed) return Future.error(const ComicException('Closed.'));
    final id = _next++;
    final c = _waiting[id] = Completer<Uint8List>();
    _out.send(('page', id, page));
    return c.future;
  }

  @override
  void measureAll() {
    if (!_closed) _out.send(('measure', 0, 0));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _failAll(const ComicException('Closed.'));
    // The worker tidies up (half-fetched files go) and ends itself.
    final gone = Completer<void>();
    _out.send(('close', 0, 0));
    Timer(const Duration(seconds: 3), () {
      if (!gone.isCompleted) gone.complete();
    });
    final exit = ReceivePort();
    _isolate.addOnExitListener(exit.sendPort);
    exit.listen((_) {
      if (!gone.isCompleted) gone.complete();
      exit.close();
    });
    await gone.future;
    exit.close();
    _in.close();
    _isolate.kill();
  }
}

class _Changed extends ChangeNotifier {
  void tell() => notifyListeners();
}

// ---- the isolate ----

final _picture = RegExp(r'\.(jpe?g|png|webp|gif|bmp)$', caseSensitive: false);

typedef _Job = ({SendPort port, String path, String? url, Map<String, String> headers});

Future<void> _work(_Job job) async {
  final commands = ReceivePort();
  job.port.send(commands.sendPort);
  final asked = Queue<(int, int)>();
  var measure = false, closing = false;
  var wake = Completer<void>();
  commands.listen((m) {
    final (what, id, page) = m as (String, int, int);
    switch (what) {
      case 'page':
        asked.add((id, page));
      case 'measure':
        measure = true;
      case 'close':
        closing = true;
    }
    if (!wake.isCompleted) wake.complete();
  });

  ByteSource? source;
  ArchiveReader? reader;
  try {
    source = await _source(job, () => closing);
    if (source.length < 8) throw const ComicException('This file is empty.');
    final head = await source.read(0, 8);
    final ArchiveFormat format;
    if (head[0] == 0x50 && head[1] == 0x4B) {
      format = const ZipFormat();
    } else if (head[0] == 0x52 && head[1] == 0x61 && head[2] == 0x72 && head[3] == 0x21) {
      format = const RarFormat();
    } else {
      throw const ComicException('This isn\'t a CBZ or CBR comic HomeTunes can open.');
    }
    // Limits, as a file from outside could claim anything.
    reader = await format.createReader(source, const ArchiveReadOptions(maxEntrySize: 256 << 20, maxEntryCount: 20000));
    final pages = [
      for (final e in reader.entries)
        if (e.isFile && _picture.hasMatch(e.path) && !e.path.contains('__MACOSX') && !e.path.split('/').last.startsWith('.')) e,
    ]..sort((a, b) => compareNatural(a.path, b.path));
    if (pages.isEmpty) throw const ComicException('There are no pictures in this file.');

    // The last few pages unpacked: the ones looked at to tell a strip are asked for next.
    final recent = <int, Uint8List>{};
    final measured = <int>{};
    Future<Uint8List> read(int i) async {
      final have = recent.remove(i);
      if (have != null) return recent[i] = have;
      final out = BytesBuilder(copy: false);
      await for (final chunk in reader!.openRead(pages[i])) {
        out.add(chunk);
      }
      final bytes = out.takeBytes();
      if (measured.add(i)) {
        final s = imageSize(bytes);
        if (s != null) job.port.send(('size', i, s.width, s.height));
      }
      recent[i] = bytes;
      if (recent.length > 4) recent.remove(recent.keys.first);
      return bytes;
    }

    // Strips or pages: the middle and the ones just inside the ends (covers and credits differ).
    var tall = 0;
    final looks = {min(1, pages.length - 1), pages.length ~/ 2, max(0, pages.length - 2)};
    for (final i in looks) {
      if (closing) break;
      try {
        final s = imageSize(await read(i));
        if (s != null && s.height > s.width * stripRatio) tall++;
      } on ComicException {
        rethrow;
      } catch (_) {} // a damaged page says so when it's shown
    }
    job.port.send(('ready', pages.length, tall * 2 >= looks.length));

    while (!closing) {
      if (asked.isNotEmpty) {
        // The page asked for last is the one being looked at.
        final (id, page) = asked.removeLast();
        try {
          job.port.send(('page', id, TransferableTypedData.fromList([await read(page)])));
        } on ComicException catch (e) {
          job.port.send(('page-failed', id, e.message));
        } catch (_) {
          job.port.send(('page-failed', id, 'This page is damaged.'));
        }
        continue;
      }
      final next = measure && measured.length < pages.length && (source is! _Fetched || source.done)
          ? Iterable<int>.generate(pages.length).where((i) => !measured.contains(i)).firstOrNull
          : null;
      if (next != null) {
        try {
          await read(next);
        } catch (_) {}
        measured.add(next);
        await Future<void>.delayed(Duration.zero); // hear about pages asked for meanwhile
        continue;
      }
      wake = Completer<void>();
      if (asked.isNotEmpty || closing) continue;
      // While it's being fetched, look again now and then for pages to measure.
      await (measure && source is _Fetched && !source.done
          ? wake.future.timeout(const Duration(milliseconds: 500), onTimeout: () {})
          : wake.future);
    }
  } on ComicException catch (e) {
    job.port.send(('failed', e.message, e.signedOut));
  } catch (_) {
    job.port.send(('failed', 'This comic is damaged and couldn\'t be opened.', false));
  }
  try {
    await reader?.close();
  } catch (_) {}
  try {
    await source?.close();
  } catch (_) {}
  commands.close();
}

Future<ByteSource> _source(_Job job, bool Function() closing) async {
  final url = job.url;
  if (await File(job.path).exists()) return FileByteSource.open(job.path);
  if (url == null) throw const ComicException('This comic isn\'t on this device.');
  return _Fetched.start(Uri.parse(url), job.headers, job.path);
}

/// A file being fetched from start to end into [path], readable meanwhile.
class _Fetched implements ByteSource {
  _Fetched._(this._http, this._url, this._headers, this.path, this.length, this._write, this._read);
  final HttpClient _http;
  final Uri _url;
  final Map<String, String> _headers;
  final String path;
  final RandomAccessFile _write;
  RandomAccessFile _read;
  @override
  final int length;
  StreamSubscription<List<int>>? _coming;
  int _have = 0;
  bool done = false;
  bool _closed = false;
  bool _writing = true;
  bool _parts = true;
  ComicException? _problem;
  Completer<void> _more = Completer<void>();

  /// Parts asked for on their own, the last few kept (a file's list of pages is many small reads).
  final _kept = <(int, Uint8List)>[];

  /// Further ahead than this, a part is asked for rather than waited for…
  static const _wait = 512 << 10;

  /// …and so is a nearer one that's this long coming (a slow connection)…
  static const _patience = Duration(milliseconds: 600);

  /// …at least this much at once.
  static const _least = 64 << 10;

  static const _lost = ComicException('The connection to the server was lost.');

  @override
  String? get name => null;

  static Future<_Fetched> start(Uri url, Map<String, String> headers, String path) async {
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await http.getUrl(url);
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw ComicException(
            res.statusCode == 401 ? 'The server needs you to sign in again.' : 'Your account isn\'t allowed to download from this server.',
            signedOut: res.statusCode == 401);
      }
      if (res.statusCode == 404) throw const ComicException('This comic isn\'t on the server any more.');
      if (res.statusCode != 200 || res.contentLength <= 0) {
        throw const ComicException('The server didn\'t send this comic.');
      }
      await Directory(File(path).parent.path).create(recursive: true);
      final part = File('$path.part');
      final write = await part.open(mode: FileMode.write);
      final f = _Fetched._(http, url, headers, path, res.contentLength, write, await part.open());
      f._coming = res.listen(f._got, onError: (Object _) => f._end(_lost), onDone: () => f._end(null), cancelOnError: true);
      return f;
    } on ComicException {
      http.close(force: true);
      rethrow;
    } catch (_) {
      http.close(force: true);
      throw const ComicException('Couldn\'t reach the server.');
    }
  }

  void _stopWriting() {
    if (_writing) _write.closeSync();
    _writing = false;
  }

  void _tell() {
    final m = _more;
    _more = Completer<void>();
    m.complete();
  }

  void _got(List<int> bytes) {
    if (_closed) return;
    try {
      _write.writeFromSync(bytes);
      _have += bytes.length;
    } on FileSystemException {
      _coming?.cancel();
      _stopWriting();
      _problem = const ComicException('There isn\'t enough space on this device to open the comic.');
    }
    _tell();
  }

  void _end(ComicException? problem) {
    if (_closed) return;
    _stopWriting();
    if (problem != null || _have != length) {
      _problem = problem ?? _lost;
    } else {
      // All here: it becomes the kept copy. (Windows won't rename a file that's open.)
      done = true;
      _read.closeSync();
      try {
        File('$path.part').renameSync(path);
        _read = File(path).openSync();
      } on FileSystemException {
        _read = File('$path.part').openSync();
      }
      _kept.clear();
    }
    _tell();
  }

  @override
  Future<Uint8List> read(int offset, int count) async {
    checkByteSourceRange(this, offset, count);
    final waited = Stopwatch()..start();
    while (true) {
      if (_closed) throw const ComicException('Closed.');
      if (offset + count <= _have) {
        _read.setPositionSync(offset);
        return _read.readSync(count);
      }
      for (final (at, bytes) in _kept) {
        if (offset >= at && offset + count <= at + bytes.length) return Uint8List.sublistView(bytes, offset - at, offset - at + count);
      }
      if (_parts && (offset + count > _have + _wait || waited.elapsed >= _patience || _problem != null)) {
        final got = await _part(offset, count);
        if (got != null) return got;
        continue;
      }
      final p = _problem;
      if (p != null) throw p;
      await (_parts ? _more.future.timeout(_patience, onTimeout: () {}) : _more.future);
    }
  }

  /// [count] bytes from [offset], asked for on their own; null when the server doesn't do that.
  Future<Uint8List?> _part(int offset, int count) async {
    final to = min(length, offset + max(count, _least));
    try {
      final req = await _http.getUrl(_url);
      _headers.forEach(req.headers.set);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$offset-${to - 1}');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 206) {
        _parts = false;
        await res.listen((_) {}).cancel();
        return null;
      }
      final out = BytesBuilder(copy: false);
      await for (final x in res.timeout(const Duration(seconds: 30))) {
        out.add(x);
      }
      final bytes = out.takeBytes();
      if (bytes.length < count) throw _lost;
      if (count < _least) {
        _kept.add((offset, bytes));
        if (_kept.length > 16) _kept.removeAt(0);
      }
      return bytes.length == count ? bytes : Uint8List.sublistView(bytes, 0, count);
    } on ComicException {
      rethrow;
    } catch (_) {
      throw _problem ?? _lost;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _coming?.cancel();
    _http.close(force: true);
    try {
      _stopWriting();
    } catch (_) {}
    try {
      _read.closeSync();
    } catch (_) {}
    if (!done) {
      try {
        File('$path.part').deleteSync();
      } catch (_) {}
    }
    _tell();
  }
}

// Opening comics (manga plan, step 2, 24 Dec 2026): real little ZIP and RAR files made here, from this
// device and from a web server that allows parts, one that doesn't, one that breaks off, and one that
// wants a new sign-in; page order, strips, sizes of each kind of picture, damaged files, and cutting
// very tall pages.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/comic_cut.dart';
import 'package:hometunes/services/comic_file.dart';
import 'package:image/image.dart' as img;
import 'package:koni_archive_core/io.dart';
import 'package:koni_zip/koni_zip.dart';
import 'package:path/path.dart' as p;

Uint8List png(int w, int h, [int shade = 0]) => img.encodePng(img.fill(img.Image(width: w, height: h), color: img.ColorRgb8(shade, 0, 0)));

int _crc(List<int> b) {
  var c = 0xFFFFFFFF;
  for (final x in b) {
    c ^= x;
    for (var i = 0; i < 8; i++) {
      c = c & 1 != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

/// A RAR 4 file holding [files] as they are (not squashed).
Uint8List rar(Map<String, List<int>> files) {
  final out = BytesBuilder();
  void u(BytesBuilder b, int v, int n) => b.add([for (var i = 0; i < n; i++) v >> (8 * i) & 0xFF]);
  void block(List<int> rest) {
    out
      ..add([_crc(rest) & 0xFF, _crc(rest) >> 8 & 0xFF])
      ..add(rest);
  }

  out.add([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]);
  block([0x73, 0, 0, 13, 0, 0, 0, 0, 0, 0, 0]);
  for (final e in files.entries) {
    final name = ascii.encode(e.key), h = BytesBuilder();
    u(h, 0x74, 1);
    u(h, 0x8000, 2);
    u(h, 32 + name.length, 2);
    u(h, e.value.length, 4);
    u(h, e.value.length, 4);
    u(h, 2, 1); // Windows
    u(h, _crc(e.value), 4);
    u(h, 0x5A210000, 4);
    u(h, 29, 1);
    u(h, 0x30, 1); // stored
    u(h, name.length, 2);
    u(h, 0x20, 4);
    h.add(name);
    block(h.takeBytes());
    out.add(e.value);
  }
  block([0x7B, 0, 0x40, 7, 0]);
  return out.takeBytes();
}

Future<void> zip(String path, Map<String, List<int>> files) async {
  final sink = await FileByteSink.create(path);
  final w = const ZipWriteFormat().openWriter(sink, const ArchiveWriteOptions());
  for (final e in files.entries) {
    await w.addBytes(ArchiveEntrySpec(path: e.key), Uint8List.fromList(e.value));
  }
  await w.close();
  await sink.close();
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hometunes_comic_file'));
  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  String at(String name) => p.join(dir.path, name);
  final pages = {
    'Book/page10.png': png(30, 40, 10),
    'Book/page2.png': png(60, 40, 2),
    'Book/page1.png': png(30, 40, 1),
    'Book/ComicInfo.xml': utf8.encode('<x/>'),
    '__MACOSX/Book/._page1.png': [1, 2, 3],
  };

  Future<void> check(ComicPages c) async {
    expect((c.count, c.tall), (3, false));
    expect([for (var i = 0; i < 3; i++) await c.page(i)], [pages['Book/page1.png'], pages['Book/page2.png'], pages['Book/page10.png']]);
    expect(c.sizeOf(1), (width: 60, height: 40));
  }

  test('a zip and a rar, whatever they\'re called; pages in number order', () async {
    await zip(at('a.cbr'), pages);
    final a = await ComicFile.open(path: at('a.cbr'));
    await check(a);
    await a.close();
    expect(() => a.page(0), throwsA(isA<ComicException>()));
    File(at('b.cbz')).writeAsBytesSync(rar(pages));
    final b = await ComicFile.open(path: at('b.cbz'));
    await check(b);
    await b.close();
  });

  test('tall pages are a strip', () async {
    await zip(at('s.cbz'), {'0.png': png(40, 30), for (var i = 1; i < 6; i++) '$i.png': png(20, 200)});
    final c = await ComicFile.open(path: at('s.cbz'));
    expect(c.tall, isTrue);
    await c.close();
  });

  test('files that aren\'t comics say so', () async {
    File(at('x')).writeAsStringSync('hello there, this is text');
    await expectLater(ComicFile.open(path: at('x')), throwsA(isA<ComicException>()));
    await zip(at('none.cbz'), {'readme.txt': [1, 2]});
    await expectLater(ComicFile.open(path: at('none.cbz')), throwsA(predicate((e) => '$e'.contains('no pictures'))));
    final good = rar({'1.png': png(30, 40)});
    good[good.length - 20] ^= 0xFF; // inside the picture
    File(at('bad.cbr')).writeAsBytesSync(good);
    final c = await ComicFile.open(path: at('bad.cbr'));
    await expectLater(c.page(0), throwsA(predicate((e) => '$e' == 'This page is damaged.')));
    await c.close();
  });

  group('from a server', () {
    late HttpServer server;
    late List<HttpHeaders> asked;
    Uri url() => Uri.parse('http://127.0.0.1:${server.port}/Items/1/Download');

    /// [stopAfter]: the whole file breaks off there. [slow]: after its first part it waits a while.
    Future<void> serve(Uint8List file, {bool parts = true, int? stopAfter, bool slow = false, int status = 200}) async {
      asked = [];
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        asked.add(r.headers);
        final range = r.headers.value('range');
        r.response.statusCode = status;
        if (status != 200) return r.response.close();
        if (range != null && parts) {
          final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
          final from = int.parse(m[1]!), to = int.parse(m[2]!) + 1;
          r.response
            ..statusCode = 206
            ..contentLength = to - from
            ..add(Uint8List.sublistView(file, from, to));
          return r.response.close();
        }
        r.response.contentLength = file.length;
        try {
          if (stopAfter != null) {
            final s = await r.response.detachSocket();
            s.add(Uint8List.sublistView(file, 0, stopAfter));
            await s.flush();
            return s.destroy();
          }
          final first = slow ? 1000 : file.length;
          r.response.add(Uint8List.sublistView(file, 0, first));
          await r.response.flush();
          if (slow) await Future<void>.delayed(const Duration(seconds: 2));
          r.response.add(Uint8List.sublistView(file, first));
          await r.response.close();
        } catch (_) {}
      });
      addTearDown(() => server.close(force: true));
    }

    // Big enough that the end is far from the start.
    Map<String, List<int>> big() => {
          for (var i = 1; i <= 6; i++) '$i.png': [...png(30, 40, i), ...List.filled(400 << 10, i)],
        };

    test('it\'s read, kept for next time, and the sign-in goes in a header', () async {
      await zip(at('src'), pages);
      await serve(File(at('src')).readAsBytesSync());
      final c = await ComicFile.open(path: at('kept'), url: url(), headers: {'Authorization': 'secret'});
      await check(c);
      for (var i = 0; i < 50 && !File(at('kept')).existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await c.close();
      expect(asked.every((h) => h.value('authorization') == 'secret'), isTrue);
      expect(File(at('kept.part')).existsSync(), isFalse);
      final from = url();
      await server.close(force: true);
      final again = await ComicFile.open(path: at('kept'), url: from);
      await check(again);
      await again.close();
    });

    test('a page far ahead doesn\'t wait for the rest; closing early leaves nothing behind', () async {
      await zip(at('src'), big());
      await serve(File(at('src')).readAsBytesSync(), slow: true);
      final watch = Stopwatch()..start();
      final c = await ComicFile.open(path: at('kept'), url: url());
      expect(await c.page(5), big()['6.png']);
      expect(watch.elapsedMilliseconds, lessThan(1900));
      expect(asked.where((h) => h.value('range') != null), isNotEmpty);
      await c.close();
      expect(File(at('kept')).existsSync() || File(at('kept.part')).existsSync(), isFalse);
    });

    test('a server that won\'t send parts is waited for', () async {
      await zip(at('src'), big());
      await serve(File(at('src')).readAsBytesSync(), parts: false, slow: true);
      final c = await ComicFile.open(path: at('kept'), url: url());
      expect(await c.page(5), big()['6.png']);
      await c.close();
    });

    test('broken off with no way to ask again: it says so', () async {
      File(at('src')).writeAsBytesSync(rar(big()));
      await serve(File(at('src')).readAsBytesSync(), parts: false, stopAfter: 900 << 10);
      await expectLater(ComicFile.open(path: at('kept'), url: url()), throwsA(predicate((e) => '$e'.contains('connection'))));
      expect(File(at('kept')).existsSync(), isFalse);
    });

    test('signed out, gone, and off', () async {
      await serve(Uint8List(1), status: 401);
      await expectLater(ComicFile.open(path: at('k'), url: url()), throwsA(predicate((e) => (e as ComicException).signedOut)));
      final gone = url();
      await server.close(force: true);
      await expectLater(ComicFile.open(path: at('k'), url: gone), throwsA(predicate((e) => '$e'.contains('reach the server'))));
      await serve(Uint8List(1), status: 404);
      await expectLater(ComicFile.open(path: at('k'), url: url()), throwsA(predicate((e) => '$e'.contains('any more'))));
    });
  });

  test('sizes from each kind of picture\'s first bytes', () {
    final i = img.Image(width: 123, height: 45);
    for (final b in [img.encodePng(i), img.encodeJpg(i), img.encodeGif(i), img.encodeBmp(i)]) {
      expect(imageSize(b), (width: 123, height: 45));
    }
    Uint8List webp(String kind, List<int> rest) => Uint8List.fromList([...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WEBP$kind'), 0, 0, 0, 0, ...rest, ...List.filled(20, 0)]);
    expect(imageSize(webp('VP8X', [0, 0, 0, 0, 122, 0, 0, 44, 0, 0])), (width: 123, height: 45));
    expect(imageSize(webp('VP8 ', [0, 0, 0, 0x9D, 1, 0x2A, 123, 0, 45, 0])), (width: 123, height: 45));
    expect(imageSize(webp('VP8L', [0x2F, 122 | 0, 44 << 6 & 0xFF, 44 >> 2, 0])), (width: 123, height: 45));
    expect(imageSize(Uint8List(40)), isNull);
  });

  test('a very tall page is cut into pieces that make the whole again', () async {
    expect(comicPieces(1600), [(0, 1600)]);
    expect(comicPieces(16000), hasLength(1));
    expect(comicPieces(22419), [(0, 8000), (8000, 8000), (16000, 6419)]);
    final tall = img.Image(width: 4, height: 17000);
    for (final px in tall) {
      px.setRgb(px.y & 0xFF, px.y >> 8, px.x);
    }
    final bytes = img.encodePng(tall);
    for (final (n, (from, rows)) in comicPieces(17000).indexed) {
      final c = await cutComicPiece(bytes, 17000, n);
      expect((c.width, c.height), (4, rows));
      expect(c.rgba.sublist(4, 8), [from & 0xFF, from >> 8, 1, 255]);
    }
  });
}

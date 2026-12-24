// Opens every comic in a folder the way the reader does and reads every page (24 Dec 2026):
//   flutter test tool/probe_comic_file.dart --dart-define=FOLDER=<folder>
// With SERVE=true each one comes from a small web server on this PC (parts allowed), as from Jellyfin,
// into a scratch folder: how soon the first page is there, and that nothing is left behind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/comic_file.dart';
import 'package:path/path.dart' as p;

Future<HttpServer> serve(File f, {int bytesPerSecond = 40 << 20}) async {
  final server = await HttpServer.bind('127.0.0.1', 0);
  server.listen((r) async {
    final length = f.lengthSync(), range = r.headers.value('range');
    var from = 0, to = length;
    if (range != null) {
      final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range)!;
      from = int.parse(m[1]!);
      to = int.parse(m[2]!) + 1;
      r.response.statusCode = 206;
    }
    r.response.contentLength = to - from;
    try {
      const block = 1 << 20;
      for (var at = from; at < to; at += block) {
        await r.response.addStream(f.openRead(at, at + block < to ? at + block : to));
        if (range == null) await Future<void>.delayed(Duration(milliseconds: block * 1000 ~/ bytesPerSecond));
      }
      await r.response.close();
    } catch (_) {}
  });
  return server;
}

void main() {
  const folder = String.fromEnvironment('FOLDER'), remote = bool.fromEnvironment('SERVE');
  test('every page of every comic', () async {
    final files = [
      for (final f in Directory(folder).listSync(recursive: true).whereType<File>())
        if (const {'.cbz', '.cbr'}.contains(p.extension(f.path).toLowerCase())) f,
    ];
    final scratch = Directory.systemTemp.createTempSync('comic_probe');
    var pages = 0, unknown = 0, highest = 0, slowest = 0;
    final first = <int>[], tall = <String, int>{};
    for (final f in files) {
      final watch = Stopwatch()..start();
      final server = remote ? await serve(f) : null;
      final c = await ComicFile.open(
          path: remote ? p.join(scratch.path, 'x') : f.path, url: server == null ? null : Uri.parse('http://127.0.0.1:${server.port}/'));
      await c.page(0);
      first.add(watch.elapsedMilliseconds);
      // ignore: avoid_print
      if (watch.elapsedMilliseconds > 1000) print('slow: ${watch.elapsedMilliseconds} ms, ${f.lengthSync() >> 20} MB, ${c.count} pages: ${p.basename(f.path)}');
      if (c.tall) tall.update(p.basename(p.dirname(f.path)), (n) => n + 1, ifAbsent: () => 1);
      for (var i = 0; i < (remote ? 3 : c.count); i++) {
        final t = Stopwatch()..start();
        final b = await c.page(i);
        if (t.elapsedMilliseconds > slowest) slowest = t.elapsedMilliseconds;
        pages++;
        final s = imageSize(b);
        if (s == null) unknown++;
        if (s != null && s.height > highest) highest = s.height;
      }
      if (remote) await c.page(c.count - 1); // the end, long before it's fetched
      await c.close();
      await server?.close(force: true);
      if (remote) {
        final left = scratch.listSync().map((e) => p.basename(e.path)).toList();
        if (left.any((x) => x.endsWith('.part'))) fail('left behind: $left');
        for (final e in scratch.listSync()) {
          e.deleteSync();
        }
      }
    }
    first.sort();
    // ignore: avoid_print
    print('${files.length} comics, $pages pages, $unknown with no size, highest $highest px, slowest page $slowest ms; '
        'first page: median ${first[first.length ~/ 2]} ms, slowest ${first.last} ms; strips: $tall');
    scratch.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 20)));
}

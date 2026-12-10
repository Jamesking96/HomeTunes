// Timeline previews made ahead of time (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md,
// Part 4): the sheets beside a file, the PC service's sheets for a server video, cutting a sheet
// into its pictures, and the seek preview using them instead of the hidden player.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/preview_sheets.dart';
import 'package:hometunes/services/seek_preview.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'seek_preview_test.dart' show FakeFrames;

/// A 10 × 10 sheet of 32 × 18 pictures, picture i shaded (i, 255 - i, 0), as Jellyfin lays them out.
Uint8List sheetJpeg({int first = 0}) {
  final sheet = img.Image(width: 320, height: 180);
  for (var i = 0; i < 100; i++) {
    img.fillRect(sheet,
        x1: (i % 10) * 32, y1: (i ~/ 10) * 18, x2: (i % 10) * 32 + 31, y2: (i ~/ 10) * 18 + 17,
        color: img.ColorRgb8((first + i) % 256, 255 - (first + i) % 256, 0));
  }
  return Uint8List.fromList(img.encodeJpg(sheet, quality: 100));
}

/// The red in the middle of a cut picture.
int redOf(Uint8List jpeg) {
  final pic = img.decodeJpg(jpeg)!;
  return pic.getPixel(pic.width ~/ 2, pic.height ~/ 2).r.toInt();
}

void main() {
  test('which picture shows a spot, and the service\'s answer read safely', () {
    const info = PreviewSheetInfo(width: 320, columns: 10, rows: 10, interval: Duration(seconds: 10), sheets: 2);
    expect(info.indexAt(Duration.zero), 0);
    expect(info.indexAt(const Duration(seconds: 25)), 2);
    expect(info.indexAt(const Duration(minutes: 17)), 102);
    expect(info.indexAt(const Duration(hours: 9)), 199); // past the end: the last picture
    final got = PreviewSheetInfo.fromJson(jsonDecode('{"width":320,"columns":10,"rows":10,"intervalMs":10000,"sheets":3}'));
    expect(got?.sheets, 3);
    expect(got?.interval, const Duration(seconds: 10));
    expect(PreviewSheetInfo.fromJson({'width': 320}), isNull);
    expect(PreviewSheetInfo.fromJson({'width': 320, 'columns': 0, 'rows': 10, 'intervalMs': 10000, 'sheets': 1}), isNull);
    expect(PreviewSheetInfo.fromJson('nonsense'), isNull);
  });

  test('a sheet is cut into its pictures, in order', () async {
    final pictures = await cutSheet(sheetJpeg(), 10, 10);
    expect(pictures, hasLength(100));
    final first = img.decodeJpg(pictures!.first)!;
    expect((first.width, first.height), (32, 18));
    expect(redOf(pictures[0]), closeTo(0, 8));
    expect(redOf(pictures[37]), closeTo(37, 8));
    expect(redOf(pictures[99]), closeTo(99, 8));
    expect(await cutSheet(Uint8List.fromList([1, 2, 3]), 10, 10), isNull);
    // Just one, for the first picture from a new sheet.
    expect(redOf((await cutOne(sheetJpeg(), 10, 10, 37))!), closeTo(37, 8));
    expect(await cutOne(sheetJpeg(), 10, 10, 100), isNull);
    expect(await cutOne(Uint8List.fromList([1, 2, 3]), 10, 10, 0), isNull);
  });

  group('beside a file', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('hometunes_sheets'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('found in Jellyfin\'s layout, and counted; none when there aren\'t any', () async {
      final video = p.join(dir.path, 'Film (2021).mkv');
      File(video).writeAsBytesSync([0]);
      expect(FolderPreviewSheets.beside(video), isNull);
      final folder = Directory(p.join(dir.path, 'Film (2021).trickplay', '320 - 10x10'))..createSync(recursive: true);
      File(p.join(folder.path, '0.jpg')).writeAsBytesSync(sheetJpeg());
      File(p.join(folder.path, '1.jpg')).writeAsBytesSync(sheetJpeg(first: 100));
      final sheets = FolderPreviewSheets.beside(video)!;
      final info = (await sheets.info())!;
      expect((info.width, info.columns, info.rows, info.sheets), (320, 10, 10, 2));
      expect(await sheets.sheet(1), isNotNull);
      expect(await sheets.sheet(2), isNull);
      // A half-made set (still being built) doesn't count.
      final other = p.join(dir.path, 'Other.mkv');
      Directory(p.join(dir.path, 'Other.trickplay.part', '320 - 10x10')).createSync(recursive: true);
      expect(FolderPreviewSheets.beside(other), isNull);
    });
  });

  test('from the PC service: what there is, and each sheet; nothing when it has none', () async {
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add('${r.url.path}?${r.url.query}');
      if (r.url.path == '/previews') {
        return r.url.queryParameters['id'] == 'abc'
            ? http.Response('{"width":320,"columns":10,"rows":10,"intervalMs":10000,"sheets":2}', 200)
            : http.Response('{"error":"no previews"}', 404);
      }
      if (r.url.path == '/previews/sheet' && r.url.queryParameters['n'] == '1') return http.Response.bytes(sheetJpeg(), 200);
      return http.Response('{"error":"no such sheet"}', 404);
    });
    final base = Uri.parse('http://pc:8097');
    final sheets = ServicePreviewSheets(base, 'abc', client: client);
    expect((await sheets.info())?.sheets, 2);
    await sheets.info();
    expect(asked.where((a) => a.startsWith('/previews?')).length, 1); // asked once
    expect(await sheets.sheet(1), isNotNull);
    expect(await sheets.sheet(5), isNull);
    expect(await ServicePreviewSheets(base, 'nope', client: client).info(), isNull);
    final away = MockClient((_) async => throw const SocketException('no'));
    expect(await ServicePreviewSheets(base, 'abc', client: away).info(), isNull);
  });

  group('the seek preview with sheets', () {
    test('uses the sheets, not the hidden player, and keeps the pictures of each sheet', () async {
      final frames = FakeFrames();
      final sheets = _MemorySheets([sheetJpeg(), sheetJpeg(first: 100)]);
      final previewer = SeekPreviewer(source: frames)..setVideo('/v/film.mkv', sheets: sheets);
      const length = Duration(minutes: 30);
      expect(previewer.hasSource, isTrue);
      previewer.request(const Duration(seconds: 25), length);
      await _until(() => previewer.frame.value != null);
      expect(redOf(previewer.frame.value!.picture), closeTo(2, 8));
      expect(frames.opened, isEmpty); // no hidden player
      // Then every picture of that sheet is kept: another spot on it shows at once.
      await _until(() => previewer.keptFor(const Duration(minutes: 5), length) != null);
      expect(sheets.fetched, [0]);
      // The second sheet, fetched once.
      previewer.request(const Duration(minutes: 20), length);
      await _until(() => sheets.fetched.length == 2);
      await _until(() => previewer.keptFor(const Duration(minutes: 20), length) != null);
      expect(redOf(previewer.keptFor(const Duration(minutes: 20), length)!), closeTo(120, 8));
      await previewer.dispose();
    });

    test('no sheets for this video: the hidden player as before', () async {
      final frames = FakeFrames();
      final previewer = SeekPreviewer(source: frames)..setVideo('/v/film.mkv', sheets: _MemorySheets(null));
      previewer.request(const Duration(minutes: 3), const Duration(minutes: 30));
      await _until(() => previewer.frame.value != null);
      expect(frames.opened, ['/v/film.mkv']);
      await previewer.dispose();
    });

    test('a server video with no sheets has no source at all', () async {
      final frames = FakeFrames();
      final previewer = SeekPreviewer(source: frames)..setVideo(null, sheets: _MemorySheets(null));
      expect(previewer.hasSource, isTrue); // until asked
      previewer.request(const Duration(minutes: 3), const Duration(minutes: 30));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(previewer.frame.value, isNull);
      expect(frames.opened, isEmpty);
      previewer.setVideo(null);
      expect(previewer.hasSource, isFalse);
      await previewer.dispose();
    });
  });
}

class _MemorySheets implements PreviewSheets {
  _MemorySheets(this.sheets);
  final List<Uint8List>? sheets;
  final fetched = <int>[];

  @override
  String get key => 'memory:${identityHashCode(this)}';

  @override
  Future<PreviewSheetInfo?> info() async => sheets == null
      ? null
      : PreviewSheetInfo(width: 32, columns: 10, rows: 10, interval: const Duration(seconds: 10), sheets: sheets!.length);

  @override
  Future<Uint8List?> sheet(int n) async {
    fetched.add(n);
    return sheets != null && n < sheets!.length ? sheets![n] : null;
  }
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

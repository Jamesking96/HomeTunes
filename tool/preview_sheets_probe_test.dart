// Live check of the timeline previews made on the PC (10 Dec 2026, media redesign Part 4): asks the
// PC's HomeTunes service for a Jellyfin video's preview sheets with HomeTunes' own code, cuts out
// the pictures at a few spots and saves them in C:\Temp\ht\preview (changes nothing).
//   flutter test tool/preview_sheets_probe_test.dart --dart-define=SERVICE=http://<PC's address>:8097 --dart-define=ITEM=<Jellyfin item id>
// ignore_for_file: avoid_print
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/preview_sheets.dart';
import 'package:hometunes/services/seek_preview.dart';

void main() {
  const service = String.fromEnvironment('SERVICE');
  const item = String.fromEnvironment('ITEM');
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');

  test('the PC service\'s preview sheets, through HomeTunes\' own code', skip: service.isEmpty || item.isEmpty ? 'needs SERVICE and ITEM' : null, () async {
    final sheets = ServicePreviewSheets(Uri.parse(service), item);
    final info = await sheets.info();
    expect(info, isNotNull, reason: 'the service has no previews for $item');
    print('info: ${info!.width} wide, ${info.columns}x${info.rows}, every ${info.interval.inSeconds}s, ${info.sheets} sheet(s)');
    final previewer = SeekPreviewer()..setVideo(null, sheets: sheets);
    Directory(out).createSync(recursive: true);
    const length = Duration(minutes: 40);
    for (final at in const [Duration(minutes: 1), Duration(minutes: 12), Duration(minutes: 25)]) {
      final started = DateTime.now();
      previewer.request(at, length);
      for (var i = 0; i < 300 && previewer.keptFor(at, length) == null && previewer.frame.value?.at != at; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final picture = previewer.keptFor(at, length) ?? previewer.frame.value?.picture;
      expect(picture, isNotNull, reason: 'no picture at $at');
      File('$out\\probe-preview-${at.inMinutes}min.jpg').writeAsBytesSync(picture!);
      print('$at: ${picture.length} bytes in ${DateTime.now().difference(started).inMilliseconds} ms');
    }
    await previewer.dispose();
  });
}

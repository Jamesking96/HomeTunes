// Timeline preview sheets (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 4).
//
// The user (10 Dec): the picture above a video's progress bar "is black sometimes, maybe there's
// a way we can cache this on the serverside so it's there no matter the platform?" The live
// preview (seek_preview.dart) only worked for files on the device; a Jellyfin video always got an
// empty black box.
//
// Now the download sorter on the PC makes each video's previews once, next to the video, in
// Jellyfin's "trickplay" layout:  <video>.trickplay/320 - 10x10/0.jpg, 1.jpg, ...  (one picture
// every 10 seconds, 320 wide, 10 across and 10 down a sheet). HomeTunes reads them:
//  * a file on this device: straight from the folder beside it (FolderPreviewSheets);
//  * a server video: from the PC's HomeTunes service beside Jellyfin, which hands out the sheets
//    of the video's file (ServicePreviewSheets; tools/subtitle_service/hts_previews.py).
// cutSheet cuts one sheet into its pictures in a background isolate.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// What a video's sheets hold: pictures [width] wide, [columns] × [rows] to a sheet, one every
/// [interval], in [sheets] sheets.
@immutable
class PreviewSheetInfo {
  const PreviewSheetInfo({
    required this.width,
    required this.columns,
    required this.rows,
    required this.interval,
    required this.sheets,
  });

  final int width, columns, rows, sheets;
  final Duration interval;

  int get perSheet => columns * rows;

  /// The number of the picture for [at] (0 = the first), within the pictures there are.
  int indexAt(Duration at) {
    if (interval <= Duration.zero || sheets <= 0) return 0;
    final i = at.inMilliseconds ~/ interval.inMilliseconds;
    return i.clamp(0, sheets * perSheet - 1);
  }

  /// From the PC service's answer; null when it isn't sensible.
  static PreviewSheetInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    int? n(Object? v) => v is int && v > 0 ? v : null;
    final width = n(j['width']), columns = n(j['columns']), rows = n(j['rows']);
    final interval = n(j['intervalMs']), sheets = n(j['sheets']);
    if (width == null || columns == null || rows == null || interval == null || sheets == null) return null;
    if (columns > 50 || rows > 50) return null;
    return PreviewSheetInfo(
        width: width, columns: columns, rows: rows, interval: Duration(milliseconds: interval), sheets: sheets);
  }
}

/// Where one video's sheets come from.
abstract class PreviewSheets {
  /// Says which video and where, so a page can tell when it's been given the same ones again.
  String get key;

  /// What there is, or null when the video has no previews (or they can't be reached).
  Future<PreviewSheetInfo?> info();

  /// Sheet [n] as a JPEG, or null.
  Future<Uint8List?> sheet(int n);
}

/// The one picture every 10 seconds the sorter (and Jellyfin, by default) makes.
const previewInterval = Duration(seconds: 10);

final _layout = RegExp(r'^(\d{2,4}) - (\d{1,2})x(\d{1,2})$');

/// The sheets beside a file on this device (`<file>.trickplay/320 - 10x10/`).
class FolderPreviewSheets implements PreviewSheets {
  FolderPreviewSheets._(this._folder, this._info);

  final String _folder;
  final PreviewSheetInfo _info;

  /// The sheets beside [videoFile], or null when it has none. The 320-wide ones if there are
  /// several sizes.
  static FolderPreviewSheets? beside(String videoFile) {
    try {
      final top = Directory('${p.withoutExtension(videoFile)}.trickplay');
      if (!top.existsSync()) return null;
      (int, int, int, int, String)? best;
      for (final d in top.listSync().whereType<Directory>()) {
        final m = _layout.firstMatch(p.basename(d.path));
        if (m == null || !File(p.join(d.path, '0.jpg')).existsSync()) continue;
        final width = int.parse(m[1]!);
        final found = ((width - 320).abs(), width, int.parse(m[2]!), int.parse(m[3]!), d.path);
        if (best == null || found.$1 < best.$1) best = found;
      }
      if (best == null) return null;
      var sheets = 0;
      while (File(p.join(best.$5, '$sheets.jpg')).existsSync()) {
        sheets++;
      }
      return FolderPreviewSheets._(
          best.$5,
          PreviewSheetInfo(width: best.$2, columns: best.$3, rows: best.$4, interval: previewInterval, sheets: sheets));
    } catch (_) {
      return null;
    }
  }

  @override
  String get key => 'folder:$_folder';

  @override
  Future<PreviewSheetInfo?> info() async => _info;

  @override
  Future<Uint8List?> sheet(int n) async {
    try {
      return await File(p.join(_folder, '$n.jpg')).readAsBytes();
    } catch (_) {
      return null;
    }
  }
}

/// A server video's sheets, from the PC's HomeTunes service ([base], e.g. `http://pc:8097`),
/// by its Jellyfin item id.
class ServicePreviewSheets implements PreviewSheets {
  ServicePreviewSheets(this.base, this.itemId, {http.Client? client}) : _http = client ?? http.Client();

  final Uri base;
  final String itemId;
  final http.Client _http;
  Future<PreviewSheetInfo?>? _info;

  @override
  String get key => 'service:$base:$itemId';

  /// Asked once per video page: a missing service or video just means no previews from here.
  @override
  Future<PreviewSheetInfo?> info() => _info ??= () async {
        try {
          final r = await _http
              .get(base.replace(path: '/previews', queryParameters: {'id': itemId}))
              .timeout(const Duration(seconds: 5));
          if (r.statusCode != 200) return null;
          return PreviewSheetInfo.fromJson(jsonDecode(r.body));
        } catch (_) {
          return null;
        }
      }();

  @override
  Future<Uint8List?> sheet(int n) async {
    try {
      final r = await _http
          .get(base.replace(path: '/previews/sheet', queryParameters: {'id': itemId, 'n': '$n'}))
          .timeout(const Duration(seconds: 20));
      return r.statusCode == 200 && r.bodyBytes.isNotEmpty ? r.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }
}

/// Cuts one picture ([index], left to right then down) out of a sheet, as a small JPEG, in a
/// background isolate: quicker than cutting the whole sheet, so the first picture from a new sheet
/// shows sooner. Null when it can't be read.
Future<Uint8List?> cutOne(Uint8List jpeg, int columns, int rows, int index) =>
    compute(_cutOne, (jpeg, columns, rows, index));

Uint8List? _cutOne((Uint8List, int, int, int) a) {
  final (jpeg, columns, rows, index) = a;
  img.Image? sheet;
  try {
    sheet = img.decodeJpg(jpeg);
  } catch (_) {
    return null;
  }
  if (sheet == null || columns <= 0 || rows <= 0 || index < 0 || index >= columns * rows) return null;
  final w = sheet.width ~/ columns, h = sheet.height ~/ rows;
  if (w <= 0 || h <= 0) return null;
  final cell = img.copyCrop(sheet, x: (index % columns) * w, y: (index ~/ columns) * h, width: w, height: h);
  return Uint8List.fromList(img.encodeJpg(cell, quality: 80));
}

/// Cuts a sheet ([columns] × [rows] pictures in one JPEG) into its pictures, as small JPEGs in
/// order (left to right, then down), in a background isolate. Null when it can't be read.
Future<List<Uint8List>?> cutSheet(Uint8List jpeg, int columns, int rows) =>
    compute(_cutSheet, (jpeg, columns, rows));

List<Uint8List>? _cutSheet((Uint8List, int, int) a) {
  final (jpeg, columns, rows) = a;
  img.Image? sheet;
  try {
    sheet = img.decodeJpg(jpeg);
  } catch (_) {
    return null; // a damaged sheet: no pictures from it
  }
  if (sheet == null || columns <= 0 || rows <= 0) return null;
  final w = sheet.width ~/ columns, h = sheet.height ~/ rows;
  if (w <= 0 || h <= 0) return null;
  return [
    for (var r = 0; r < rows; r++)
      for (var c = 0; c < columns; c++)
        Uint8List.fromList(img.encodeJpg(img.copyCrop(sheet, x: c * w, y: r * h, width: w, height: h), quality: 80)),
  ];
}

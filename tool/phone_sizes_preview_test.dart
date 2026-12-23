// Draws the Videos tab on a phone-sized screen at every card size (23 Dec 2026) into
// C:\Temp\ht\preview\phone-*.png; a card that doesn't fit its row fails the test.
//   flutter test tool/phone_sizes_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/equalizer_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/settings/settings_groups.dart' show CardPage, CardSize;
import 'package:hometunes/state/update_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/videos_screen.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:image/image.dart' as img;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');

  testWidgets('Card sizes on a phone', (tester) async {
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
        await loader.load();
      }
    });
    // ignore: invalid_use_of_visible_for_testing_member
    PackageInfo.setMockInitialValues(
        appName: 'HomeTunes', packageName: 'x', version: '0.1.40', buildNumber: '32', buildSignature: '');
    Directory(out).createSync(recursive: true);
    final dir = freshPreviewFolder('hometunes_phone_sizes_preview');
    final vids = Directory(p.join(dir.path, 'Videos'))..createSync();
    final data = Directory(p.join(dir.path, 'data'))..createSync();
    final names = {
      'TV/Harbour Days/Season 1 - First Light': ['Harbour.Days.S01E01.Arrival.mkv', 'Harbour.Days.S01E02.The.Storm.mkv'],
      'TV/Harbour Days/Season 2': ['Harbour.Days.S02E01.Lanterns.mkv', 'Harbour.Days.S02E02.Home.Again.mkv'],
      'TV/Harbour Days/Extras': ['Behind the scenes.mp4'],
      'Holiday 2024': ['Beach morning.mp4', 'Mountain.Walk.2024.webm', 'Night market.mov'],
      'Films': ['Paper.Boats.1998.avi', 'The_Long_Road_(2011).mkv'],
    };
    for (final e in names.entries) {
      final d = Directory(p.join(vids.path, e.key))..createSync(recursive: true);
      for (final n in e.value) {
        File(p.join(d.path, n)).writeAsBytesSync([0]);
      }
    }

    // Made in real time (not the test's pretend clock), or their queued work would never run.
    late final Storage storage;
    late final LibraryModel lib;
    late final VideoLibraryModel videos;
    await tester.runAsync(() async {
      storage = Storage.at(data);
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
      await lib.addVideoFolder(vids.path);
      await videos.scan();
      // Plain generated pictures as thumbnails, and a few watched places.
      final thumbs = Directory(p.join(storage.artDir, 'video'))..createSync(recursive: true);
      var i = 0;
      for (final v in videos.videos) {
        final pic = img.Image(width: 480, height: 270);
        final hue = (i * 47) % 360;
        img.fillRect(pic, x1: 0, y1: 0, x2: 479, y2: 269, color: _hsv(hue, 0.45, 0.55));
        img.fillCircle(pic, x: 360, y: 90, radius: 50, color: _hsv(hue + 40, 0.3, 0.9));
        img.fillRect(pic, x1: 0, y1: 190, x2: 479, y2: 269, color: _hsv(hue + 180, 0.4, 0.35));
        final f = File(p.join(thumbs.path, 'preview$i.jpg'))..writeAsBytesSync(img.encodeJpg(pic));
        i++;
        // ignore: invalid_use_of_visible_for_testing_member
        videos.debugSetThumb(v.id, f.path, Duration(minutes: 20 + i * 7));
      }
      final list = videos.videos;
      videos.savePlace(list[0].id, const Duration(minutes: 12), const Duration(minutes: 27));
      // A moment apart, so the newest is always the same one (Continue watching's order).
      await Future<void>.delayed(const Duration(milliseconds: 20));
      videos.savePlace(list[5].id, const Duration(minutes: 40), const Duration(minutes: 62));
      await videos.setWatched([list[1].id, list[2].id], true);
      await videos.setFavourite(videos.collectionNamed('Harbour Days')!, true);
      // A tall poster chosen for Harbour Days (shown whole over a blurred copy).
      final poster = img.Image(width: 400, height: 600);
      img.fillRect(poster, x1: 0, y1: 0, x2: 399, y2: 599, color: _hsv(20, 0.6, 0.5));
      img.fillRect(poster, x1: 40, y1: 60, x2: 360, y2: 160, color: _hsv(50, 0.2, 0.95));
      img.fillCircle(poster, x: 200, y: 400, radius: 120, color: _hsv(200, 0.5, 0.8));
      await videos.setPoster(videos.collectionNamed('Harbour Days')!, img.encodeJpg(poster));
      // Its card is tall (Edit collection › Poster shape); the others stay wide.
      await videos.setCollectionShape(videos.collectionNamed('Harbour Days')!, PictureShape.tall);
      await videos.settle();
    });

    final nav = AppNav();
    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();

    Future<void> show(Widget home) async {
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: videos),
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider(create: (_) => EqualizerModel(storage)),
          ChangeNotifierProvider(create: (_) => UpdateModel(storage, readVersion: () async => '0.1.40')),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: home),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300))); // pictures load
      await tester.pumpAndSettle();
    }

    Future<void> shoot(String name) => tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final png = await (await b.toImage()).toByteData(format: ui.ImageByteFormat.png);
          File('$out\\$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        });

    for (final size in CardSize.values) {
      await tester.runAsync(() => lib.settings.layout.setCardSize(CardPage.videos, size));
      await show(VideosScreen(key: UniqueKey()));
      await shoot('phone-collections-${size.name}');
      await tester.tap(find.text('Every video').first);
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();
      await shoot('phone-videos-${size.name}');
    }
    // And on its side.
    tester.view.physicalSize = const Size(914, 411);
    await tester.runAsync(() => lib.settings.layout.setCardSize(CardPage.videos, CardSize.auto));
    await show(VideosScreen(key: UniqueKey()));
    await shoot('phone-collections-side');
  });
}


img.Color _hsv(int hue, double s, double v) {
  final c = HSVColor.fromAHSV(1, (hue % 360).toDouble(), s, v).toColor();
  return img.ColorRgb8((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round());
}

// A fixed folder (emptied first), so the same path shows in the pictures every run and
// tool\compare_previews.ps1 can compare them byte for byte (8 Oct 2026).
Directory freshPreviewFolder(String name) {
  final d = Directory('C:\\Temp\\ht\\preview-data\\$name');
  if (d.existsSync()) d.deleteSync(recursive: true);
  return d..createSync(recursive: true);
}

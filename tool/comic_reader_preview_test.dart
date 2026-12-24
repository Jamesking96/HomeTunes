// Draws the manga reader off-screen into C:\Temp\ht\preview (nothing is shown on the PC): a page and two
// pages side by side on the PC, and a page, a strip and the join between two pieces of a very tall
// strip on a phone. The pages are made here: plain panels.
//   flutter test tool/comic_reader_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/comic_file.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/comic_names.dart';
import 'package:hometunes/state/comics_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/screens/comic_reader_screen.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

class _Pages implements ComicPages {
  _Pages(this.pictures, {this.tall = false});
  final List<Uint8List> pictures;
  @override
  final bool tall;
  @override
  int get count => pictures.length;
  @override
  Listenable get sizes => ChangeNotifier();
  @override
  ({int width, int height})? sizeOf(int page) => imageSize(pictures[page]);
  @override
  Future<Uint8List> page(int page) async => pictures[page];
  @override
  void measureAll() {}
  @override
  Future<void> close() async {}
}

Uint8List _page(int n) {
  final p = img.fill(img.Image(width: 600, height: 900), color: img.ColorRgb8(245, 245, 240));
  for (final (i, (x, y, w, h)) in [(30, 30, 540, 260), (30, 310, 260, 270), (310, 310, 260, 270), (30, 600, 540, 270)].indexed) {
    img.fillRect(p, x1: x, y1: y, x2: x + w, y2: y + h, color: img.ColorRgb8(60 + 40 * i, 90 + n * 15, 150 - 20 * i));
    img.drawRect(p, x1: x, y1: y, x2: x + w, y2: y + h, color: img.ColorRgb8(0, 0, 0), thickness: 4);
  }
  img.drawString(p, '${n + 1}', font: img.arial48, x: 280, y: 430, color: img.ColorRgb8(255, 255, 255));
  return img.encodeJpg(p);
}

/// 17,000 high: a slanted line all the way down shows any break where the pieces meet (at 8,000).
Uint8List _strip() {
  final p = img.Image(width: 800, height: 17000);
  for (final px in p) {
    final on = (px.x - px.y ~/ 2) % 400 < 40;
    px.setRgb(on ? 255 : 40, on ? 200 : 60 + px.y % 1000 ~/ 10, 110);
  }
  return img.encodeJpg(p);
}

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');
  testWidgets('reader previews', (tester) async {
    final dir = Directory(r'C:\Temp\ht\preview-data\hometunes_reader_preview');
    late List<Uint8List> pages;
    late Uint8List strip;
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        await (FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())))).load();
        await (FontLoader('Segoe UI')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())))).load();
      }
      final icons = File('${Platform.environment['FLUTTER_ROOT']}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf');
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
      }
      if (dir.existsSync()) dir.deleteSync(recursive: true);
      dir.createSync(recursive: true);
      Directory(out).createSync(recursive: true);
      pages = [for (var i = 0; i < 8; i++) _page(i)];
      strip = _strip();
    });
    final storage = Storage.at(dir);
    final lib = LibraryModel(storage);
    final comics = ComicsModel(storage)
      ..setServerComics('s', [
        for (final n in [1, 2, 3]) comicBook(id: 'b$n', file: 'Night Harbour v0$n.cbz', folder: 'Night Harbour', folderKey: 's|n'),
      ]);
    addTearDown(tester.view.reset);

    Future<void> shoot(String name, Size size, ComicPages file, {double dots = 1, List<LogicalKeyboardKey> keys = const []}) async {
      final key = GlobalKey();
      tester.view.physicalSize = size * dots;
      tester.view.devicePixelRatio = dots;
      await tester.pumpWidget(MultiProvider(
        key: UniqueKey(),
        providers: [...libraryProviders(lib), ChangeNotifierProvider.value(value: comics)],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Roboto'),
            home: ComicReaderScreen(series: comics.series.single, book: comics.series.single.books[1], open: (_) async => file),
          ),
        ),
      ));
      Future<void> wait(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await wait(8);
      for (final k in keys) {
        await tester.sendKeyEvent(k);
        await wait(4);
      }
      // Long enough for a tall page to be cut.
      await wait(file.tall ? 90 : 8);
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await b.toImage(pixelRatio: dots)).toByteData(format: ui.ImageByteFormat.png);
        File('$out\\$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    const pc = Size(1280, 800), phone = Size(412, 892);
    await shoot('reader-pc', pc, _Pages(pages));
    await tester.runAsync(() => lib.settings.layout.setComicsTwoPages(true));
    await shoot('reader-pc-two', pc, _Pages(pages), keys: [LogicalKeyboardKey.arrowRight]);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await shoot('reader-phone', phone, _Pages(pages), dots: 2);
    // At 412 wide the first join is 4,120 down.
    await shoot('reader-phone-join', phone, _Pages([strip, strip], tall: true), dots: 2.625, keys: [for (var i = 0; i < 5; i++) LogicalKeyboardKey.pageDown]);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}

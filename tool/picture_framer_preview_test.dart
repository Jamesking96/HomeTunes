// Pictures of "Move and scale" (23 Dec 2026), to --dart-define=OUT=<folder>. The picture is painted here.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/ui/screens/video_pictures/picture_framer.dart';
import 'package:hometunes/ui/theme.dart';

Future<List<int>> _painted() async {
  const s = Size(1600, 900);
  final r = ui.PictureRecorder();
  final c = Canvas(r);
  c.drawRect(Offset.zero & s, Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 900), const [Color(0xFF5B78B8), Color(0xFFE0A070)]));
  c.drawCircle(const Offset(1150, 330), 110, Paint()..color = const Color(0xFFFFE9B0));
  c.drawPath(Path()..addPolygon(const [Offset(0, 900), Offset(350, 380), Offset(650, 760), Offset(900, 520), Offset(1300, 900)], true), Paint()..color = const Color(0xFF23415A));
  c.drawRect(const Rect.fromLTWH(1330, 560, 150, 340), Paint()..color = const Color(0xFF7A2E3A));
  final i = await r.endRecording().toImage(1600, 900);
  return (await i.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');
  testWidgets('pictures', (tester) async {
    late List<int> bytes;
    await tester.runAsync(() async {
      for (final (family, file) in [
        ('Segoe UI', r'C:\Windows\Fonts\segoeui.ttf'),
        ('Segoe UI', r'C:\Windows\Fonts\segoeuib.ttf'),
        ('MaterialIcons', '${Platform.environment['FLUTTER_ROOT']}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())))).load();
      }
      bytes = await _painted();
    });
    final key = GlobalKey();
    for (final (name, window, aspect, background, smaller) in [
      ('poster', const Size(1300, 850), 2 / 3, false, false),
      ('poster-smaller', const Size(1300, 850), 2 / 3, false, true),
      ('background', const Size(1300, 850), 1080 / 340, true, false),
      ('phone', const Size(400, 800), 2 / 3, false, false),
      ('phone-background', const Size(360, 640), 1.8, true, false),
      ('phone-side', const Size(800, 380), 800 / 340, true, false),
    ]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = window;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => background
                    ? showBackgroundFramer(context, bytes, aspect: aspect, maxWidth: 1280, server: 'Den')
                    : showPictureFramer(context, bytes,
                    title: 'Move and scale the poster',
                    aspect: aspect, shapes: true, allowSmaller: true, maxWidth: 1280),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ));
      await tester.runAsync(() async {
        await tester.tap(find.text('go'));
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pumpAndSettle();
      for (var i = 0; smaller && i < 4; i++) {
        await tester.tap(find.byTooltip('Smaller'));
        await tester.pump();
      }
      if (background) await tester.drag(find.byKey(const ValueKey('picture-framer')), const Offset(0, -60));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out\\framer-$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  });
}

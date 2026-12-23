// "Move and scale" before a poster or background is set (ui/screens/video_pictures/picture_framer.dart).
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/ui/screens/video_pictures/picture_framer.dart';
import 'package:image/image.dart' as img;

void main() {
  const wide = Size(1600, 900);

  group('the sums', () {
    test('starts just covering the frame, and the picture can\'t leave it', () {
      final f = PictureFraming(image: wide, aspect: 2 / 3);
      expect(f.frame.size, const Size(600, 900));
      expect(f.frame.center, const Offset(800, 450));
      expect(f.moved(const Offset(-5000, 80)).frame, const Rect.fromLTWH(0, 0, 600, 900));
      expect(f.scaled(0.1).scale, 1); // not smaller, unless allowed
      expect(f.scaled(99).scale, PictureFraming.most);
    });

    test('scaling keeps the point under the pointer still', () {
      final f = PictureFraming(image: wide, aspect: 1);
      final g = f.scaled(2, on: const Offset(0.25, 0.75));
      expect(g.frame.width, 450);
      expect(g.frame.left + 0.25 * g.frame.width, closeTo(f.frame.left + 0.25 * f.frame.width, 0.001));
      expect(g.frame.top + 0.75 * g.frame.height, closeTo(f.frame.top + 0.75 * f.frame.height, 0.001));
    });

    test('a poster can shrink to the whole picture in the middle of its frame', () {
      final f = PictureFraming(image: wide, aspect: 2 / 3, allowSmaller: true).scaled(0);
      expect(f.frame.width, closeTo(1600, 0.001));
      expect(f.frame.center, const Offset(800, 450));
      expect(f.crop().width, closeTo(1600, 0.001));
      expect(f.crop().height, closeTo(900, 0.001));
    });

    test('a background keeps some of what\'s under its frame, as far as the picture goes', () {
      final f = PictureFraming(image: wide, aspect: 4, scale: 2, center: Offset.zero);
      expect(f.crop(), const Rect.fromLTWH(0, 0, 800, 200));
      expect(f.crop(keepBelow: 16 / 9), const Rect.fromLTWH(0, 0, 800, 450));
      expect(f.moved(const Offset(0, 5000)).crop(keepBelow: 16 / 9).bottom, 900);
      // A frame taller than that already (a phone held upright) is left alone.
      expect(PictureFraming(image: wide, aspect: 1).crop(keepBelow: 16 / 9), const Rect.fromLTWH(350, 0, 900, 900));
    });
  });

  // Left half red, right half blue.
  List<int> picture({int w = 400, int h = 200}) {
    final p = img.Image(width: w, height: h);
    img.fillRect(p, x1: 0, y1: 0, x2: w ~/ 2 - 1, y2: h, color: img.ColorRgb8(255, 0, 0));
    img.fillRect(p, x1: w ~/ 2, y1: 0, x2: w, y2: h, color: img.ColorRgb8(0, 0, 255));
    return img.encodePng(p);
  }

  late Future<List<int>?> result;
  Future<void> open(WidgetTester tester,
      {Size window = const Size(1200, 900), double aspect = 1, bool shapes = false, bool smaller = false, bool background = false, int maxWidth = 1280}) async {
    tester.view.physicalSize = window;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bytes = picture();
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => result = showPictureFramer(context, bytes,
              title: 'Move and scale the poster', aspect: aspect, shapes: shapes, allowSmaller: smaller, background: background, maxWidth: maxWidth),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.runAsync(() async {
      await tester.tap(find.text('go'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('Move and scale the poster'), findsOneWidget);
  }

  Future<img.Image?> use(WidgetTester tester, {String button = 'Use this'}) async {
    List<int>? got;
    await tester.runAsync(() async {
      await tester.tap(find.text(button));
      got = await result.timeout(const Duration(seconds: 10));
    });
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(seconds: 2));
    return got == null ? null : img.decodeJpg(Uint8List.fromList(got!));
  }

  bool red(img.Pixel p) => p.r > 200 && p.b < 60;
  bool blue(img.Pixel p) => p.b > 200 && p.r < 60;

  testWidgets('dragging moves it: what\'s in the frame is what\'s kept', (tester) async {
    await open(tester);
    await tester.drag(find.byKey(const ValueKey('picture-framer')), const Offset(2000, 0));
    await tester.pump();
    final got = (await use(tester))!;
    expect((got.width, got.height), (200, 200));
    expect(red(got.getPixel(3, 100)) && red(got.getPixel(190, 100)), isTrue);
  });

  testWidgets('the wheel, the slider and the keys scale and move it; Start again; Cancel', (tester) async {
    await open(tester);
    Slider slider() => tester.widget(find.byKey(const ValueKey('picture-framer-scale')));
    expect(slider().value, 0);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(tester.getCenter(find.byKey(const ValueKey('picture-framer')))));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -300)));
    await tester.pump();
    final wheel = slider().value;
    expect(wheel, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pump();
    expect(slider().value, lessThan(wheel));
    await tester.tap(find.text('Start again'));
    await tester.pump();
    expect(slider().value, 0);
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // moves the picture left: its right side shows
    }
    await tester.pump();
    final got = (await use(tester))!;
    expect(blue(got.getPixel(10, 100)) && blue(got.getPixel(190, 100)), isTrue);

    await open(tester);
    expect(await use(tester, button: 'Cancel'), isNull);
  });

  testWidgets('two fingers scale it', (tester) async {
    await open(tester);
    final c = tester.getCenter(find.byKey(const ValueKey('picture-framer')));
    final a = await tester.startGesture(c - const Offset(40, 0), pointer: 7);
    final b = await tester.startGesture(c + const Offset(40, 0), pointer: 8);
    for (var i = 0; i < 8; i++) {
      await a.moveBy(const Offset(-10, 0));
      await b.moveBy(const Offset(10, 0));
    }
    await a.up();
    await b.up();
    await tester.pump();
    final got = (await use(tester))!;
    expect(got.width, inInclusiveRange(50, 120)); // about a third to a half of the 200 there was
    expect(red(got.getPixel(2, 20)) && blue(got.getPixel(got.width - 3, 20)), isTrue);
  });

  testWidgets('a poster: another shape, and smaller than its frame keeps all of it', (tester) async {
    await open(tester, aspect: 2 / 3, shapes: true, smaller: true);
    await tester.tap(find.text('Wide'));
    await tester.pump();
    final slider = find.byKey(const ValueKey('picture-framer-scale'));
    await tester.drag(slider, const Offset(-2000, 0));
    await tester.pump();
    final got = (await use(tester))!;
    expect((got.width, got.height), (400, 200));
  });

  testWidgets('never bigger than it should be, and it fits small screens', (tester) async {
    for (final w in const [Size(360, 640), Size(740, 340), Size(480, 420), Size(1200, 900)]) {
      await open(tester, window: w, aspect: 2, shapes: true, smaller: true, maxWidth: 100);
      expect(tester.takeException(), isNull, reason: '$w');
      expect(tester.getSize(find.byKey(const ValueKey('picture-framer'))).height, greaterThan(100), reason: '$w');
      await tester.ensureVisible(find.text('Use this'));
      final got = (await use(tester))!;
      expect((got.width, got.height), (100, 50));
    }
  });

  testWidgets('a background can go to the server too, as an ordinary wide picture', (tester) async {
    for (final tick in [true, false]) {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late Future<({List<int> bytes, List<int>? forServer, bool send})?> framed;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => framed = showBackgroundFramer(context, picture(w: 1600, h: 900), aspect: 4, maxWidth: 1280, server: 'Den'),
            child: const Text('go'),
          ),
        ),
      ));
      await tester.runAsync(() async {
        await tester.tap(find.text('go'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pumpAndSettle();
      expect(find.text('Use it on Den too'), findsOneWidget);
      if (!tick) await tester.tap(find.text('Use it on Den too'));
      await tester.drag(find.byKey(const ValueKey('picture-framer')), const Offset(0, -5000)); // to the picture's bottom
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.text('Use this'));
        final got = (await framed.timeout(const Duration(seconds: 10)))!;
        final here = img.decodeJpg(Uint8List.fromList(got.bytes))!;
        expect((here.width, here.height), (1280, 320));
        expect(got.send, tick);
        if (tick) {
          final there = img.decodeJpg(Uint8List.fromList(got.forServer!))!;
          expect((there.width, there.height), (1600, 900));
        } else {
          expect(got.forServer, isNull);
        }
      });
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 2));
    }
  });

  testWidgets('something that isn\'t a picture is refused', (tester) async {
    await tester.runAsync(() => expectLater(decodePicture([1, 2, 3]), throwsFormatException));
  });
}

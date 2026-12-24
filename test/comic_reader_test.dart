// The manga reader (manga plan, step 2, 24 Dec 2026) with a pretend file: turning pages by key, tap and
// wheel in both directions, two pages side by side, strips, zoom, the place being saved and gone back
// to, finishing and reading on, and what it says when a file won't open.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/comic.dart';
import 'package:hometunes/services/comic_file.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/comic_names.dart';
import 'package:hometunes/state/comics_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/screens/comic_reader_screen.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

final _picture = img.encodePng(img.Image(width: 2, height: 3));

class _Told extends ChangeNotifier {
  void tell() => notifyListeners();
}

class FakePages implements ComicPages {
  FakePages(this.count, {this.tall = false, this.wide = const {}, this.known = true});
  @override
  final int count;
  @override
  final bool tall;
  final Set<int> wide;
  bool known;
  bool closed = false;
  final _told = _Told();

  void learn() {
    known = true;
    _told.tell();
  }

  @override
  Listenable get sizes => _told;
  @override
  ({int width, int height})? sizeOf(int page) => !known
      ? null
      : tall
          ? (width: 800, height: 8000)
          : wide.contains(page)
              ? (width: 2000, height: 1500)
              : (width: 1000, height: 1500);
  @override
  Future<Uint8List> page(int page) async => _picture;
  @override
  void measureAll() {}
  @override
  Future<void> close() async => closed = true;
}

void main() {
  test('two pages side by side: the cover and double pictures stay on their own', () {
    expect(comicViews(4, two: false), [[0], [1], [2], [3]]);
    expect(comicViews(6, two: true), [[0], [1, 2], [3, 4], [5]]);
    expect(comicViews(7, two: true, wide: (i) => i == 2), [[0], [1], [2], [3, 4], [5, 6]]);
    expect(comicViews(1, two: true), [[0]]);
  });

  late Directory dir;
  late ComicsModel comics;
  late LibraryModel lib;
  late Map<String, FakePages> files;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_reader');
    final storage = Storage.at(dir);
    lib = LibraryModel(storage);
    comics = ComicsModel(storage)
      ..setServerComics('s', [
        for (final n in [1, 2]) comicBook(id: 'b$n', file: 'Tale v0$n.cbz', folder: 'Tale', folderKey: 's|Tale'),
      ]);
    files = {'b1': FakePages(6), 'b2': FakePages(3)};
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  ComicSeries series() => comics.series.single;

  Future<void> open(WidgetTester tester,
      {String book = 'b1', Size size = const Size(800, 1000), Future<ComicPages> Function(ComicBook)? opener}) async {
    // A PC unless the test says a phone (Flutter's own tests are phones).
    debugDefaultTargetPlatformOverride ??= TargetPlatform.windows;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MultiProvider(
      providers: [...libraryProviders(lib), ChangeNotifierProvider.value(value: comics)],
      child: MaterialApp(navigatorKey: nav, home: const Scaffold(body: Text('the series'))),
    ));
    unawaited(nav.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => ComicReaderScreen(
            series: series(),
            book: series().books.firstWhere((b) => b.id == book),
            open: opener ?? (b) async => files[b.id] = FakePages(files[b.id]!.count, tall: files[b.id]!.tall, wide: files[b.id]!.wide)))));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// (Spinners never settle, as the pretend pictures aren't drawn in a test's time.)
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await settle(tester);
  }

  String shown(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('comic-page'))).data!;

  Future<void> leave(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(ComicReaderScreen), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('keys turn pages; the place is saved, and it opens there next time', (tester) async {
    await open(tester);
    expect(shown(tester), '1 / 6');
    expect(find.byKey(const ValueKey('comic-full')), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.space);
    await press(tester, LogicalKeyboardKey.pageDown);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(shown(tester), '3 / 6');
    final file = files['b1']!;
    await leave(tester);
    expect(file.closed, isTrue);
    final place = comics.placeOf(series().books.first)!;
    expect((place.page, place.pages), (2, 6));
    expect(comics.stateOf(series()), ComicState.inProgress);
    expect(comics.nextIn(series()).id, 'b1');
    await open(tester);
    expect(shown(tester), '3 / 6');
    await leave(tester);
  });

  testWidgets('just looking at the cover isn\'t starting it', (tester) async {
    await open(tester);
    await leave(tester);
    expect(comics.placeOf(series().books.first), isNull);
  });

  testWidgets('taps on the sides turn, the middle shows and hides the bars', (tester) async {
    await open(tester);
    bool bars() => tester.widget<AnimatedOpacity>(find.ancestor(of: find.byKey(const ValueKey('comic-page')), matching: find.byType(AnimatedOpacity))).opacity == 1;
    expect(bars(), isTrue);
    await tester.tapAt(const Offset(780, 500));
    await settle(tester);
    expect((shown(tester), bars()), ('2 / 6', false)); // turning hides them
    await tester.tapAt(const Offset(400, 500));
    await settle(tester);
    expect((shown(tester), bars()), ('2 / 6', true));
    await tester.tapAt(const Offset(20, 500));
    await settle(tester);
    expect(shown(tester), '1 / 6');
    await leave(tester);
  });

  testWidgets('right to left: everything the other way, and remembered for the series', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('comic-style')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('comic-style-rightToLeft')));
    await settle(tester);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(shown(tester), '2 / 6');
    await tester.tapAt(const Offset(20, 500));
    await settle(tester);
    expect(shown(tester), '3 / 6');
    await tester.dragFrom(const Offset(100, 500), const Offset(600, 0));
    await settle(tester);
    expect(shown(tester), '4 / 6');
    await leave(tester);
    expect(comics.styleOf(series()), ComicStyle.rightToLeft);
  });

  testWidgets('the wheel turns pages, and with Ctrl it zooms; zoomed, a tap at the side stays', (tester) async {
    await open(tester);
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(const Offset(400, 500));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 100), timeStamp: const Duration(seconds: 1)));
    await settle(tester);
    expect(shown(tester), '2 / 6');
    double scale() => tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.getMaxScaleOnAxis();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (var i = 0; i < 4; i++) {
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -100)));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect((shown(tester), scale() > 1.5), ('2 / 6', true));
    await tester.tapAt(const Offset(780, 500));
    await settle(tester);
    expect(shown(tester), '2 / 6');
    await press(tester, LogicalKeyboardKey.digit0);
    expect(scale(), 1);
    await leave(tester);
  });

  testWidgets('two pages in a wide window; a double picture found later keeps your page', (tester) async {
    files['b1'] = FakePages(8);
    final late = FakePages(8, wide: {3}, known: false);
    await tester.runAsync(() => lib.settings.layout.setComicsTwoPages(true));
    await open(tester, size: const Size(1400, 900), opener: (_) async => late);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight); // 4 and 5, as far as it knows
    expect(shown(tester), '4 / 8');
    late.learn(); // 4 is a double: on its own
    await settle(tester);
    expect(shown(tester), '4 / 8');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(shown(tester), '5 / 8');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(shown(tester), '7 / 8');
    await leave(tester);
    await tester.runAsync(() => lib.settings.layout.setComicsTwoPages(false));
  });

  testWidgets('the last page finishes it; the next volume is offered, then read', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      await press(tester, LogicalKeyboardKey.end);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    expect(shown(tester), '6 / 6');
    expect(comics.isFinished(series().books.first), isTrue);
    expect(comics.placeOf(series().books.first), isNull);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(shown(tester), 'The end');
    expect(find.text('Read Volume 2'), findsOneWidget);
    final first = files['b1']!;
    await tester.tap(find.byKey(const ValueKey('comic-read-next')));
    await settle(tester);
    expect((shown(tester), first.closed), ('1 / 3', true));
    await press(tester, LogicalKeyboardKey.end);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(find.textContaining('That\'s the last one'), findsOneWidget);
    await leave(tester);
    expect(comics.stateOf(series()), ComicState.finished);
  });

  testWidgets('a strip scrolls, and comes back to the same spot part-way down a page', (tester) async {
    files['b1'] = FakePages(6, tall: true);
    await open(tester);
    expect(find.byType(InteractiveViewer), findsNothing);
    // Each page is 8,000 high at 800 wide.
    for (var i = 0; i < 12; i++) {
      await press(tester, LogicalKeyboardKey.pageDown);
    }
    expect(shown(tester), '2 / 6');
    await leave(tester);
    final place = comics.placeOf(series().books.first)!;
    expect(place.page, 1);
    expect(place.down, closeTo((12 * 850 - 8000) / 8000, 0.01));
    await open(tester);
    await settle(tester);
    expect(shown(tester), '2 / 6');
    // Back up over the page before, which grows upwards.
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.pageUp);
    }
    expect(shown(tester), '1 / 6');
    // The slider goes straight to a page; zooming keeps it.
    await press(tester, LogicalKeyboardKey.end);
    expect(shown(tester), '6 / 6');
    expect(comics.isFinished(series().books.first), isFalse); // its end isn't reached yet
    await press(tester, LogicalKeyboardKey.equal);
    expect(shown(tester), '6 / 6');
    for (var i = 0; i < 14; i++) {
      await press(tester, LogicalKeyboardKey.pageDown);
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    expect(comics.isFinished(series().books.first), isTrue);
    await leave(tester);
  });

  testWidgets('the zoom buttons, for pages and for strips', (tester) async {
    String zoom() => tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('comic-zoom')), matching: find.byType(Text))).data!;
    bool on(String key) => tester.widget<IconButton>(find.byKey(ValueKey(key))).onPressed != null;
    Future<void> tap(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await settle(tester);
    }

    await open(tester);
    expect((zoom(), on('comic-zoom-out')), ('100%', false));
    await tap('comic-zoom-in');
    await tap('comic-zoom-in');
    expect((zoom(), on('comic-zoom-out')), ('156%', true));
    await tap('comic-zoom-out');
    expect(zoom(), '125%');
    await tap('comic-zoom');
    expect(zoom(), '100%');
    for (var i = 0; i < 9; i++) {
      await tap('comic-zoom-in');
    }
    expect((zoom(), on('comic-zoom-in')), ('500%', false));
    // The keys still turn the page after pressing them, and the next page starts as it fits.
    await press(tester, LogicalKeyboardKey.pageDown);
    expect((shown(tester), zoom()), ('2 / 6', '100%'));
    await leave(tester);

    files['b2'] = FakePages(4, tall: true);
    await open(tester, book: 'b2');
    double width() => tester.getSize(find.byKey(const ValueKey('comic-strip-0'))).width;
    await tap('comic-zoom-out');
    expect(zoom(), '80%');
    await tap('comic-zoom');
    await tap('comic-zoom-in');
    expect((zoom(), width()), ('125%', 1000));
    await leave(tester);
  });

  testWidgets('a phone: swipe, pinch, and no full-screen button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await open(tester, size: const Size(400, 800));
    expect(find.byKey(const ValueKey('comic-full')), findsNothing);
    await tester.dragFrom(const Offset(300, 400), const Offset(-250, 0));
    await settle(tester);
    expect(shown(tester), '2 / 6');
    final a = await tester.startGesture(const Offset(180, 400)), b = await tester.startGesture(const Offset(220, 400));
    for (var i = 0; i < 10; i++) {
      await a.moveBy(const Offset(-8, 0));
      await b.moveBy(const Offset(8, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await settle(tester);
    expect(shown(tester), '2 / 6');
    expect(tester.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.getMaxScaleOnAxis(), greaterThan(1.5));
    await leave(tester);
  });

  testWidgets('a file that won\'t open says why, and can be tried again', (tester) async {
    var tries = 0;
    await open(tester, opener: (_) async => tries++ == 0 ? throw const ComicException('Couldn\'t reach the server.') : FakePages(4));
    expect(find.text('Couldn\'t reach the server.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('comic-again')));
    await settle(tester);
    expect(shown(tester), '1 / 4');
    await leave(tester);
  });
}

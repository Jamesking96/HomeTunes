// Turning the phone sideways takes a playing video full screen, and upright brings it back
// (23 Dec 2026). media_kit's own full screen needs the video engine, so it's stood in for here.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/ui/widgets/turn_full_screen.dart';

const upright = Size(411, 914), onItsSide = Size(914, 411);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  TurnAction ask(TurnFullScreen t, {bool phone = true, required bool sideways, bool playing = true, bool full = false, bool inFront = true}) =>
      t.next(phone: phone, sideways: sideways, playing: playing, full: full, inFront: inFront);

  // media_kit's own full screen, asked for on the computer the tests run on.
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (_) async => null));

  testWidgets('in and out by turning; the screen isn\'t locked, so it can turn back', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      calls.add(c);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final t = TurnFullScreen();
    expect(ask(t, sideways: false), TurnAction.none);
    expect(ask(t, sideways: true), TurnAction.enter);
    await t.onEnter();
    expect(calls.where((c) => c.method == 'SystemChrome.setPreferredOrientations'), isEmpty);
    expect(ask(t, sideways: true, full: true), TurnAction.none);
    expect(ask(t, sideways: false, full: true), TurnAction.leave);
    await t.onExit();
    expect(ask(t, sideways: true), TurnAction.enter); // and again
  });

  test('leaving full screen while still sideways stays left until it\'s been upright', () async {
    final t = TurnFullScreen();
    expect(ask(t, sideways: true), TurnAction.enter);
    expect(ask(t, sideways: true), TurnAction.none);
    expect(ask(t, sideways: false), TurnAction.none);
    expect(ask(t, sideways: true), TurnAction.enter);
  });

  test('not while paused, covered or on another tab; goes once it plays', () {
    final t = TurnFullScreen();
    expect(ask(t, sideways: true, playing: false), TurnAction.none);
    expect(ask(t, sideways: true, inFront: false), TurnAction.none);
    expect(ask(t, sideways: true), TurnAction.enter);
    expect(ask(TurnFullScreen(), phone: false, sideways: true), TurnAction.none);
  });

  testWidgets('switched off: turning does nothing, and the button locks it as it always did', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (c) async {
      calls.add(c.method);
      return null;
    });
    final t = TurnFullScreen();
    TurnAction off({required bool sideways, bool full = false}) =>
        t.next(on: false, phone: true, sideways: sideways, playing: true, full: full, inFront: true);
    expect(off(sideways: true), TurnAction.none);
    await t.onEnter(); // the Full screen button, with the phone already sideways
    expect(off(sideways: false, full: true), TurnAction.none); // not brought back by turning
    await t.onExit();
    expect(off(sideways: false), TurnAction.none);
    expect(ask(t, sideways: false), TurnAction.none);
    expect(ask(t, sideways: true), TurnAction.enter); // on again
  });

  testWidgets('the Full screen button on an upright phone still locks it sideways', (tester) async {
    final t = TurnFullScreen();
    ask(t, sideways: false);
    await t.onEnter();
    // Still upright for a moment while the screen turns: not a reason to leave.
    expect(ask(t, sideways: false, full: true), TurnAction.none);
    expect(ask(t, sideways: true, full: true), TurnAction.none);
    await t.onExit();
    expect(ask(t, sideways: true), TurnAction.none); // left with its button, still sideways
  });

  group('on screen', () {
    late StreamController<bool> changes;
    late bool playing;
    late int entered;
    setUp(() {
      changes = StreamController.broadcast();
      playing = true;
      entered = 0;
    });
    tearDown(() => changes.close());

    var on = true;
    Widget app({int tab = 0}) => MaterialApp(
          home: IndexedStack(index: tab, children: [
            TurnFullScreenWatcher(
              turn: turn,
              on: () => on,
              playing: () => playing,
              changes: [changes.stream],
              full: false,
              onEnter: () => entered++,
              child: const Scaffold(body: Text('video')),
            ),
            const SizedBox(),
          ]),
        );

    Future<void> hold(WidgetTester tester, Size size) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    testWidgets('turning a phone with a video playing', (tester) async {
      addTearDown(tester.view.reset);
      turn = TurnFullScreen();
      await hold(tester, upright);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(entered, 0);
      await hold(tester, onItsSide);
      expect(entered, 1);
    });

    testWidgets('switched off in Settings', (tester) async {
      addTearDown(tester.view.reset);
      addTearDown(() => on = true);
      turn = TurnFullScreen();
      on = false;
      await hold(tester, upright);
      await tester.pumpWidget(app());
      await hold(tester, onItsSide);
      expect(entered, 0);
    });

    testWidgets('paused, then played on its side', (tester) async {
      addTearDown(tester.view.reset);
      turn = TurnFullScreen();
      playing = false;
      await hold(tester, onItsSide);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(entered, 0);
      playing = true;
      changes.add(true);
      await tester.pumpAndSettle();
      expect(entered, 1);
    });

    testWidgets('not from another tab or under a dialog', (tester) async {
      addTearDown(tester.view.reset);
      turn = TurnFullScreen();
      await hold(tester, upright);
      await tester.pumpWidget(app(tab: 1));
      await hold(tester, onItsSide);
      expect(entered, 0);
      await hold(tester, upright);
      await tester.pumpWidget(app());
      unawaited(showDialog<void>(context: tester.element(find.text('video')), builder: (_) => const Text('dialog')));
      await tester.pumpAndSettle();
      await hold(tester, onItsSide);
      expect(entered, 0);
    });

    testWidgets('not a tablet, a computer or half of a split screen', (tester) async {
      addTearDown(tester.view.reset);
      turn = TurnFullScreen();
      await hold(tester, const Size(1280, 800));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await hold(tester, const Size(411, 270));
      expect(entered, 0);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await hold(tester, onItsSide);
      expect(entered, 0);
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

late TurnFullScreen turn;

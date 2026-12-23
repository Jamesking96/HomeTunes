// The phone's video controls with the real engine (23 Dec 2026): a finger on the timeline reaches
// it (the buttons used to lie on top of it), and the buttons still get theirs. Draws them into
// C:\Temp\ht\preview\phone-controls-*.png.
//   flutter test tool/bench/phone_controls_test.dart --dart-define=LIBMPV=<libmpv-2.dll>
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_player_look.dart';
import 'package:hometunes/ui/widgets/video_controls_look.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

void main() {
  const lib = String.fromEnvironment('LIBMPV');

  testWidgets('the timeline and the buttons each get their own touches', (tester) async {
    // There's no window to draw the video in here; the controls don't need one.
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (_) async => null);
    late Player player;
    late VideoController controller;
    await tester.runAsync(() async {
      final root = Platform.environment['FLUTTER_ROOT'];
      final icons = File('$root\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf');
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
      }
      MediaKit.ensureInitialized(libmpv: lib.isEmpty ? null : lib);
      player = Player();
      controller = VideoController(player);
    });
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(411, 231);
    var pressed = 0;
    MaterialVideoControlsThemeData theme(bool full) => phoneControlsTheme(VideoPlayerLook.standard, Colors.orange,
        bar: [
          for (final i in [Icons.skip_previous_rounded, Icons.replay_10, Icons.forward_10, Icons.skip_next_rounded])
            MaterialCustomButton(icon: Icon(i), onPressed: () => pressed++),
          const Spacer(),
          const MaterialFullscreenButton(),
        ],
        skipBack: const Duration(seconds: 10),
        skipForward: const Duration(seconds: 10),
        full: full);
    final key = GlobalKey();
    for (final full in [false, true]) {
      if (full) tester.view.physicalSize = const Size(914, 411);
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          home: MaterialVideoControlsTheme(
            key: ValueKey(full),
            normal: theme(full),
            fullscreen: theme(full),
            child: Video(controller: controller, controls: MaterialVideoControls),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      if (find.byType(MaterialSeekBar).evaluate().isEmpty) {
        await tester.tapAt(const Offset(200, 40)); // brings the controls up
        await tester.pump(const Duration(milliseconds: 600));
      }
      final bar = find.descendant(of: find.byType(MaterialSeekBar), matching: find.byType(LayoutBuilder));
      final rect = tester.getRect(bar);
      expect(rect.height, PhoneSeekBar.height);
      final inside = tester.renderObject(bar);
      // Everywhere along it, top to bottom.
      for (final x in [0.02, 0.25, 0.5, 0.75, 0.98]) {
        for (final y in [2.0, 22.0, 42.0]) {
          final hit = tester.hitTestOnBinding(Offset(rect.left + rect.width * x, rect.top + y));
          expect(hit.path.any((e) => e.target == inside), isTrue, reason: 'at $x, $y (full: $full)');
        }
      }
      final button = tester.getRect(find.byIcon(Icons.replay_10));
      expect(button.top, greaterThanOrEqualTo(rect.bottom));
      final before = pressed;
      await tester.tapAt(button.center);
      await tester.pump(const Duration(milliseconds: 400));
      expect(pressed, before + 1);
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await b.toImage(pixelRatio: 2)).toByteData(format: ui.ImageByteFormat.png);
        Directory(r'C:\Temp\ht\preview').createSync(recursive: true);
        File('C:\\Temp\\ht\\preview\\phone-controls-${full ? 'full' : 'page'}.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
    unawaited(player.dispose()); // (never finishes here: there's no window to let go of)
  }, timeout: const Timeout(Duration(minutes: 1)));
}

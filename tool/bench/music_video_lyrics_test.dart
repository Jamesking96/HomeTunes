// Lyrics over a music video in media_kit's real full screen (23 Dec 2026): the button brings them in
// there, a line can be clicked, and coming back the page still has them on.
//   flutter test tool/bench/music_video_lyrics_test.dart --dart-define=LIBMPV=<libmpv-2.dll>
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/lyrics_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/widgets/music_video_view.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../../test/now_playing_small_window_test.dart' show FakePlayer, song;

class _Player extends FakePlayer {
  _Player(super.t);
  Duration? wentTo;
  @override
  Future<void> seek(Duration position) async => wentTo = position;
}

void main() {
  const lib = String.fromEnvironment('LIBMPV');
  testWidgets('full screen and back', (tester) async {
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.alexmercerind/media_kit_video'), (_) async => null);
    late Player player;
    late VideoController controller;
    await tester.runAsync(() async {
      MediaKit.ensureInitialized(libmpv: lib.isEmpty ? null : lib);
      player = Player();
      controller = VideoController(player);
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.reset);
    final storage = Storage.at(Directory.systemTemp.createTempSync('hometunes_mv_lyrics'));
    final library = LibraryModel(storage)..tracks = [song];
    final on = ValueNotifier(false);
    final music = _Player(song);
    final Track playing = music.current!;
    expect(playing.title, 'Paper Lanterns');
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(library),
        ChangeNotifierProvider(
            create: (_) => LyricsModel(library, storage, readLocal: (_) async => (tags: null, lrc: '[00:00.00]First line\n[00:07.00]Second line'))),
        ChangeNotifierProvider<PlayerModel>.value(value: music),
      ],
      child: MaterialApp(home: Scaffold(body: Video(controller: controller, controls: (_) => MusicVideoControls(lyrics: on)))),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    await settle();
    await tester.tap(find.byTooltip('Full screen'));
    await settle();
    expect(find.byTooltip('Leave full screen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('music-video-lyrics-button')));
    await settle();
    expect(on.value, isTrue);
    await tester.tap(find.text('Second line'));
    await settle();
    expect(music.wentTo, const Duration(seconds: 7));
    expect(find.byTooltip('Leave full screen'), findsOneWidget); // still in full screen
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle();
    expect(find.byTooltip('Leave full screen'), findsNothing);
    expect(find.byKey(const ValueKey('music-video-lyrics')), findsNothing); // the page has its own beside the video
    expect(on.value, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    // Not waited for: with no window to draw in, it never says it's done.
    unawaited(player.dispose());
    await tester.pump(const Duration(seconds: 4));
  });
}

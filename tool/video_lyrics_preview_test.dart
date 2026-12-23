// ignore_for_file: invalid_use_of_visible_for_testing_member
// Pictures of Now Playing on a PC with a music video and lyrics together (23 Dec 2026), to C:\Temp\ht\preview
// (or --dart-define=OUT=<folder>). The video is a painted stand-in; the words are invented.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/track.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/lyrics_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/sleep_timer.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/now_playing_screen.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/widgets/music_video_view.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../test/now_playing_small_window_test.dart' show FakePlayer;

const _lines = [
  'The lamps are lit along the wall', 'The tide is coming in', 'A paper boat, a harbour light', 'A place we might have been', '',
  'So leave the window open wide', 'And let the morning through', 'The ferry bell is counting down', 'The river counts it too',
];

class _NoVideo extends Fake implements VideoState {
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => 'no video';
}

class _Playing extends FakePlayer {
  _Playing(super.t);
  @override
  Duration get position => const Duration(seconds: 11);
  @override
  bool get playing => true;
}

Widget _picture() => const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF6B7FA8), Color(0xFFC9A27E), Color(0xFF23415A)], stops: [0, 0.55, 0.56]),
      ),
      child: SizedBox.expand(),
    );

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');
  testWidgets('pictures', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await tester.runAsync(() async {
      for (final (family, file) in [
        ('Segoe UI', r'C:\Windows\Fonts\segoeui.ttf'),
        ('Segoe UI', r'C:\Windows\Fonts\segoeuib.ttf'),
        ('MaterialIcons', '${Platform.environment['FLUTTER_ROOT']}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf'),
      ]) {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(file).readAsBytesSync())))).load();
      }
    });
    final dir = Directory.systemTemp.createTempSync('hometunes_video_lyrics_preview');
    final storage = Storage.at(dir);
    final video = File('${dir.path}\\Paper Lanterns.mp4')..writeAsBytesSync([0]);
    final song = Track(
      id: 'local:x', source: TrackSource.local, title: 'Paper Lanterns', artist: 'Harbour Lights', album: 'First Light', albumArtist: 'Harbour Lights',
      duration: const Duration(minutes: 3), path: '${dir.path}\\Paper Lanterns.mp3', video: video.path);
    final lib = LibraryModel(storage)..tracks = [song];
    lib.settings.folders.folders = [dir.path];
    final player = _Playing(song);
    final lrc = [for (final (i, l) in _lines.indexed) '[00:${(i * 5).toString().padLeft(2, '0')}.00]$l'].join('\n');
    final on = ValueNotifier(true);
    NowPlayingScreen.videoStandIn = (overlay) => AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(fit: StackFit.expand, children: [_picture(), if (overlay) MusicVideoControls(overlay: true, lyrics: on)]),
        );
    final key = GlobalKey();
    final full = Scaffold(
      body: Stack(fit: StackFit.expand, children: [_picture(), FullscreenInheritedWidget(parent: _NoVideo(), child: MusicVideoControls(lyrics: on))]),
    );
    for (final (name, size, big, page) in [
      ('wide', const Size(1600, 950), false, null), ('enlarged', const Size(1600, 950), true, null), ('middling', const Size(760, 800), false, null),
      ('narrow', const Size(500, 900), false, null), ('short', const Size(1100, 480), false, null), ('smallest', const Size(480, 420), false, null),
      ('full-screen', const Size(1920, 1080), false, full),
    ]) {
      NowPlayingScreen.videoWasEnlarged = big;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider(create: (_) => LyricsModel(lib, storage, readLocal: (_) async => (tags: null, lrc: lrc))),
          ChangeNotifierProvider(create: (_) => PlaylistsModel(storage)),
          ChangeNotifierProvider<PlayerModel>.value(value: player),
          ChangeNotifierProvider(create: (_) => SleepTimer(player, lib)),
          ChangeNotifierProvider(create: (_) => AppNav()),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: page ?? const NowPlayingScreen(showLyrics: true)),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out\\video-lyrics-$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    NowPlayingScreen.videoStandIn = null;
    debugDefaultTargetPlatformOverride = null;
  });
}

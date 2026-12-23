// A music video and the lyrics at the same time on a PC (23 Dec 2026, the user's request), in every
// shape of window and in full screen. The video itself needs the video engine, so it's stood in for.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import 'package:hometunes/ui/widgets/lyrics_view.dart';
import 'package:hometunes/ui/widgets/music_video_view.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'now_playing_small_window_test.dart' show FakePlayer;

// Invented words.
const words = '[00:00.00]The lamps are lit along the wall\n[00:05.00]The tide is coming in';

/// Counts how often it's started from the beginning.
class _Video extends StatefulWidget {
  const _Video(this.overlay);
  final bool overlay;
  static int started = 0;

  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  @override
  void initState() {
    super.initState();
    _Video.started++;
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(key: ValueKey('video, controls over it: ${widget.overlay}'), color: Colors.indigo),
      );
}

/// Only there so that the controls take themselves to be in full screen.
class _NoVideo extends Fake implements VideoState {
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) => 'no video';
}

void main() {
  late Directory dir;
  late Storage storage;
  late Track song;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_video_lyrics');
    storage = Storage.at(dir);
    final video = File(p.join(dir.path, 'Paper Lanterns.mp4'))..writeAsBytesSync([0]);
    song = Track(
      id: 'local:${dir.path}/Paper Lanterns.mp3',
      source: TrackSource.local,
      title: 'Paper Lanterns',
      artist: 'Band',
      album: 'First Light',
      albumArtist: 'Band',
      duration: const Duration(minutes: 3),
      path: p.join(dir.path, 'Paper Lanterns.mp3'),
      video: video.path,
    );
    _Video.started = 0;
    NowPlayingScreen.videoStandIn = _Video.new;
  });
  tearDown(() async {
    NowPlayingScreen.videoStandIn = null;
    NowPlayingScreen.lyricsWereOpen = false;
    NowPlayingScreen.videoWasEnlarged = false;
    debugDefaultTargetPlatformOverride = null;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> pump(WidgetTester tester, Size size, Widget child) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lib = LibraryModel(storage)..tracks = [song];
    lib.settings.folders.folders = [dir.path]; // only videos in the library's folders are shown
    final player = FakePlayer(song);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ...libraryProviders(lib),
        ChangeNotifierProvider(create: (_) => LyricsModel(lib, storage, readLocal: (_) async => (tags: null, lrc: words))),
        ChangeNotifierProvider(create: (_) => PlaylistsModel(storage)),
        ChangeNotifierProvider<PlayerModel>.value(value: player),
        ChangeNotifierProvider(create: (_) => SleepTimer(player, lib)),
        ChangeNotifierProvider(create: (_) => AppNav()),
      ],
      child: MaterialApp(home: child),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Finder video(bool overlay) => find.byKey(ValueKey('video, controls over it: $overlay'));
  final line = find.text('The tide is coming in');

  /// Both are there, on the page, not over each other; and the lyrics really loaded.
  void together(WidgetTester tester, {required bool overlay, required bool beside}) {
    expect(tester.takeException(), isNull);
    expect(video(overlay), findsOneWidget);
    expect(line, findsOneWidget);
    final v = tester.getRect(video(overlay)), l = tester.getRect(find.byType(LyricsView));
    expect(v.overlaps(l), isFalse, reason: '$v and $l');
    expect(beside ? l.left >= v.right : l.top >= v.bottom, isTrue, reason: '$v and $l');
    expect(v.width, greaterThan(200));
    expect(l.width, greaterThan(230));
    expect(l.height, greaterThan(100));
  }

  void pcTest(String name, Future<void> Function(WidgetTester) body) => testWidgets(name, (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        try {
          await body(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

  for (final (name, size, overlay, beside) in const [
    ('a big window', Size(1600, 950), false, true),
    ('just wide enough for the panel', Size(900, 700), false, true),
    ('a middling window', Size(760, 800), false, true),
    ('a narrow, tall window', Size(500, 900), false, false),
    ('a short, wide window', Size(1100, 480), true, true),
    ('the smallest window', Size(480, 420), true, false),
  ]) {
    pcTest('together in $name', (tester) async {
      await pump(tester, size, const NowPlayingScreen(showLyrics: true));
      together(tester, overlay: overlay, beside: beside);
    });
  }

  pcTest('together with the video enlarged', (tester) async {
    NowPlayingScreen.videoWasEnlarged = true;
    await pump(tester, const Size(1600, 950), const NowPlayingScreen(showLyrics: true));
    together(tester, overlay: false, beside: true);
  });

  pcTest('the Lyrics button brings them in beside the video, and takes them away', (tester) async {
    await pump(tester, const Size(760, 800), const NowPlayingScreen(showLyrics: false));
    expect(line, findsNothing);
    await tester.tap(find.byTooltip('Lyrics'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    together(tester, overlay: false, beside: true);
    expect(NowPlayingScreen.lyricsWereOpen, isTrue);
    await tester.tap(find.byTooltip('Hide lyrics'));
    await tester.pump();
    expect(line, findsNothing);
    expect(video(false), findsOneWidget);
  });

  pcTest('the video carries on as the window changes shape and the lyrics come and go', (tester) async {
    await pump(tester, const Size(1600, 950), const NowPlayingScreen(showLyrics: true));
    for (final size in const [Size(760, 800), Size(500, 900), Size(1100, 480), Size(480, 420), Size(760, 800)]) {
      tester.view.physicalSize = size;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byTooltip('Hide lyrics'));
    await tester.pump();
    await tester.tap(find.byTooltip('Lyrics'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(_Video.started, 1);
  });

  testWidgets('a phone is as it was: the lyrics take the video\'s place', (tester) async {
    await pump(tester, const Size(411, 900), const NowPlayingScreen(showLyrics: true));
    expect(line, findsOneWidget);
    expect(video(false), findsNothing);
  });

  group('full screen', () {
    Widget fullScreen(ValueNotifier<bool>? lyrics) => Scaffold(
          backgroundColor: Colors.black,
          body: FullscreenInheritedWidget(parent: _NoVideo(), child: MusicVideoControls(lyrics: lyrics)),
        );

    pcTest('the lyrics are over the right of the picture, clear of the controls', (tester) async {
      final on = ValueNotifier(false);
      addTearDown(on.dispose);
      await pump(tester, const Size(1920, 1080), fullScreen(on));
      final panel = find.byKey(const ValueKey('music-video-lyrics'));
      expect(panel, findsNothing);
      await tester.tap(find.byKey(const ValueKey('music-video-lyrics-button')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(on.value, isTrue);
      expect(line, findsOneWidget);
      final r = tester.getRect(panel);
      expect(r.left, greaterThan(1000));
      expect(r.bottom, lessThan(tester.getRect(find.byKey(const ValueKey('music-video-seek'))).top));
      await tester.pump(const Duration(seconds: 4)); // the controls go, the lyrics stay
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getRect(panel).bottom, greaterThan(1000));
      expect(tester.takeException(), isNull);
    });

    testWidgets('no button or lyrics on a phone', (tester) async {
      await pump(tester, const Size(914, 411), fullScreen(null));
      expect(find.byKey(const ValueKey('music-video-lyrics-button')), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}

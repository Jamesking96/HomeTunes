// The video page's playback, without the page or the real engine (refactor phase 5): a
// VideoSession driving a FakeVideoEngine over a real VideoLibraryModel (a two-season series made
// of empty files).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/models/video_segments.dart';
import 'package:hometunes/services/engine/video_engine.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/remote_videos.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/state/video_session.dart';
import 'package:hometunes/state/settings/type_languages.dart';
import 'package:hometunes/state/settings/settings_groups.dart' show SkipMode;
import 'package:hometunes/state/video_shuffle.dart';
import 'package:path/path.dart' as p;

import 'fake_audio_engine.dart';
import 'fake_video_engine.dart';

void main() {
  late Directory dir;
  late LibraryModel lib;
  late VideoLibraryModel videos;
  late FakeAudioEngine musicEngine;
  late PlayerModel music;
  late FakeVideoEngine engine;
  VideoSession? session;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('hometunes_video_session');
    final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    lib = LibraryModel(storage);
    videos = VideoLibraryModel(storage, lib);
    final show = p.join(dir.path, 'vids', 'TV', 'Silo');
    for (var s = 1; s <= 2; s++) {
      final season = Directory(p.join(show, 'Season $s'))..createSync(recursive: true);
      for (var e = 1; e <= 2; e++) {
        File(p.join(season.path, 'Silo S0${s}E0$e.mkv')).writeAsBytesSync([1]);
      }
    }
    await lib.addVideoFolder(p.join(dir.path, 'vids'));
    await videos.scan();
    musicEngine = FakeAudioEngine();
    music = PlayerModel(lib, engine: musicEngine);
    engine = FakeVideoEngine();
    session = null;
  });

  tearDown(() async {
    session?.dispose();
    music.dispose();
    await pumpEventQueue();
    await videos.settle();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    dir.deleteSync(recursive: true);
  });

  String idOf(String name) => videos.videos.firstWhere((v) => p.basenameWithoutExtension(v.path) == name).id;
  VideoItem item(String name) => videos.byId(idOf(name))!;

  VideoSession start(String name, {void Function(Duration)? onCarryOn, VideoShuffle? shuffle}) => session = VideoSession(
        engine: engine,
        videos: videos,
        music: music,
        videoId: idOf(name),
        onCarryOn: onCarryOn,
        shuffle: shuffle,
        upNextTick: const Duration(milliseconds: 1),
        tracksSettle: Duration.zero,
        openingTimeout: const Duration(seconds: 1),
      );

  Future<void> settle() => pumpEventQueue();

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(ok(), isTrue);
  }

  test('opens the video at its collection\'s speed', () async {
    videos.rememberSpeed(item('Silo S01E01').collection, 1.5);
    final s = start('Silo S01E01');
    await settle();
    expect(engine.calls, containsAllInOrder(['open Silo S01E01', 'rate 1.5']));
    expect(s.speed, 1.5);
    expect(s.opening, isTrue);
    engine.loaded();
    engine.moveTo(const Duration(seconds: 1));
    expect(s.opening, isFalse); // moving: it's showing
  });

  test('carries on from its place, a little earlier, and Start over goes back to the start', () async {
    final id = idOf('Silo S01E02');
    videos.savePlace(id, const Duration(minutes: 5), const Duration(minutes: 20));
    Duration? offered;
    final s = start('Silo S01E02', onCarryOn: (d) => offered = d);
    await settle();
    final expected = const Duration(minutes: 5) - PlayerModel.resumeRewind(Duration.zero);
    expect(engine.calls.first, 'open Silo S01E02 at $expected');
    expect(offered, expected);
    await s.startOver();
    expect(engine.calls.last, 'seek ${Duration.zero}');
  });

  test('the end counts as watched, then Up next opens the next episode by itself', () async {
    final s = start('Silo S01E01');
    await settle();
    engine.loaded();
    engine.finish();
    expect(videos.placeOf(idOf('Silo S01E01'))!.watched, isTrue);
    expect(s.upNext?.id, idOf('Silo S01E02'));
    expect(s.countdown, 10);
    await until(() => engine.openName == 'Silo S01E02');
    expect(s.id, idOf('Silo S01E02'));
    expect(s.shownId.value, idOf('Silo S01E02'));
    expect(s.upNext, isNull);
  });

  test('Up next can be cancelled, and the last episode has none', () async {
    final s = start('Silo S01E02');
    await settle();
    engine.loaded();
    engine.finish();
    expect(s.upNext?.id, idOf('Silo S02E01')); // on into the next season
    s.cancelUpNext();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(engine.openName, 'Silo S01E02');
    expect(s.upNext, isNull);

    s.goTo(idOf('Silo S02E02'));
    await settle();
    engine.loaded();
    engine.finish();
    expect(s.upNext, isNull);
  });

  test('next and previous go across seasons, and each press moves on again (0.1.71)', () async {
    final s = start('Silo S01E02');
    await settle();
    s.jump(forward: true);
    await settle();
    expect(engine.openName, 'Silo S02E01');
    s.jump(forward: true); // 0.1.71: this replayed S02E01
    await settle();
    expect(engine.openName, 'Silo S02E02');
    expect(s.neighbour(s.id, forward: true), isNull);
    s.jump(forward: true); // the end: nothing happens
    await settle();
    expect(engine.openName, 'Silo S02E02');
    // (Each press settles first: two presses in the same instant can open in the wrong order, as
    // they could before phase 5; a person can't press that fast.)
    s.jump(forward: false);
    await settle();
    s.jump(forward: false);
    await settle();
    expect(engine.openName, 'Silo S01E02');
    expect(s.shownId.value, idOf('Silo S01E02'));
  });

  test('the place is saved on pause, and when the page closes', () async {
    final s = start('Silo S01E01');
    await settle();
    engine.loaded();
    engine.moveTo(const Duration(minutes: 3));
    engine.setPlaying(false);
    final place = videos.placeOf(idOf('Silo S01E01'))!;
    expect(place.position, const Duration(minutes: 3));
    expect(place.watched, isFalse);

    engine.setPlaying(true);
    engine.moveTo(const Duration(minutes: 7));
    s.dispose();
    session = null;
    await settle();
    expect(videos.placeOf(idOf('Silo S01E01'))!.position, const Duration(minutes: 7));
    expect(engine.disposed, isTrue);
  });

  test('the audio and subtitles chosen are used for the rest of the collection', () async {
    final collection = item('Silo S01E01').collection;
    videos.rememberTrackChoice(collection,
        audio: const TrackPick(language: 'jpn'), subtitles: const TrackPick(language: 'eng', title: 'Signs'));
    final s = start('Silo S01E01');
    await settle();
    engine.loaded(
      audio: const [MediaTrack('1', language: 'eng'), MediaTrack('2', language: 'jpn')],
      subtitles: const [MediaTrack('1', language: 'eng', title: 'Full'), MediaTrack('2', language: 'eng', title: 'Signs')],
    );
    await until(() => s.sid == '2');
    expect(engine.calls, containsAllInOrder(['audio 2', 'subtitles 2']));
    expect(s.aid, '2');
    expect(s.tracksSetUp, isTrue);

    // Subtitles off: remembered for the next episode too.
    await s.chooseSubtitles(null);
    expect(engine.calls.last, 'subtitles off');
    expect(s.sid, 'no');
    expect(videos.trackChoiceFor(collection).subtitles!.off, isTrue);
    s.jump(forward: true);
    await settle();
    engine.loaded(subtitles: const [MediaTrack('1', language: 'eng', title: 'Full')]);
    await until(() => s.sid == 'no');
    expect(engine.calls.last, 'subtitles off');
  });

  // 19 Dec 2026, Part 9: Settings › Videos › Languages fills in where the show has no choice.
  test('the type\'s language choices are used when the show has none of its own', () async {
    await lib.settings.video.setTypeLanguages(
        'TV', const TypeLanguages(sound: 'jpn', subtitles: SubtitleWant.language, subtitleLanguage: 'eng'));
    final s = start('Silo S01E01');
    await settle();
    engine.loaded(
      audio: const [MediaTrack('1', language: 'eng'), MediaTrack('2', language: 'jpn')],
      subtitles: const [MediaTrack('1', language: 'eng', title: 'Signs'), MediaTrack('2', language: 'eng', title: 'Full')],
    );
    await until(() => s.sid == '2');
    expect(engine.calls, containsAllInOrder(['audio 2', 'subtitles 2']));

    // A choice made in the player for the show wins over the type's.
    await s.chooseAudio(const MediaTrack('1', language: 'eng'));
    final before = engine.calls.length;
    s.jump(forward: true);
    await settle();
    engine.loaded(audio: const [MediaTrack('1', language: 'eng'), MediaTrack('2', language: 'jpn')]);
    await until(() => s.aid == '1');
    expect(engine.calls.sublist(before), isNot(contains('audio 2')));
    expect(s.aid, '1');
  });

  // 19 Dec 2026, Part 9: intros and credits from the file the sorter saves beside the video.
  group('intros and credits', () {
    void sideFile(String name, List<List<Object>> segs) {
      final v = item(name);
      File('${p.withoutExtension(v.path)}.segments.json').writeAsStringSync(jsonEncode({
        'version': 1,
        'segments': [
          for (final x in segs) {'type': x[0], 'start': x[1], 'end': x[2], 'source': 'test'},
        ],
      }));
    }

    test('Skip intro shows while the intro plays; Undo goes back', () async {
      sideFile('Silo S01E01', [['intro', 60, 150], ['credits', 1100, 1180]]);
      final s = start('Silo S01E01');
      await settle();
      engine.loaded();
      await until(() => s.segments.length == 2);
      engine.moveTo(const Duration(seconds: 10));
      expect(s.skippable, isNull);
      engine.moveTo(const Duration(seconds: 70));
      expect(s.skippable?.kind, SegmentKind.intro);
      expect(s.autoSkip, isNull); // a button by default, nothing by itself
      s.skipSegment();
      expect(engine.calls.last, 'seek ${const Duration(seconds: 150)}');
      expect(s.skipped?.segment.kind, SegmentKind.intro);
      expect(s.skippable, isNull);
      s.undoSkip();
      expect(engine.calls.last, 'seek ${const Duration(seconds: 70)}');
      expect(s.skipped, isNull);
    });

    test('the credits: watched, and Next episode counts down; Watch credits leaves the usual Up next', () async {
      sideFile('Silo S01E01', [['intro', 60, 150], ['credits', 1100, 1180]]);
      final s = start('Silo S01E01');
      await settle();
      engine.loaded(); // 20 minutes
      await until(() => s.segments.isNotEmpty);
      engine.moveTo(const Duration(seconds: 1105));
      expect(videos.placeOf(idOf('Silo S01E01'))!.watched, isTrue);
      expect(s.upNext?.id, idOf('Silo S01E02'));
      expect(s.upNextAtCredits, isTrue);
      expect(s.countdown, 10);
      s.cancelUpNext(); // Watch credits
      expect(s.upNext, isNull);
      expect(s.upNextAtCredits, isFalse);
      engine.moveTo(const Duration(seconds: 1150));
      expect(s.upNext, isNull); // not again
      engine.finish();
      expect(s.upNext?.id, idOf('Silo S01E02'));
      expect(s.upNextAtCredits, isFalse);
    });

    test('a scene after the credits: Next episode shows without counting down', () async {
      sideFile('Silo S01E01', [['credits', 600, 700]]);
      final s = start('Silo S01E01');
      await settle();
      engine.loaded();
      await until(() => s.segments.isNotEmpty);
      engine.moveTo(const Duration(seconds: 610));
      expect(s.upNext?.id, idOf('Silo S01E02'));
      expect(s.countdown, 0);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.openName, 'Silo S01E01');
    });

    test('Skip automatically, straight away (with the first episode too)', () async {
      await lib.settings.video.setSkipping(intros: SkipMode.automatic, autoSeconds: 0, autoFirst: true);
      sideFile('Silo S01E01', [['intro', 60, 150]]);
      final s = start('Silo S01E01');
      await settle();
      engine.loaded();
      await until(() => s.segments.isNotEmpty);
      engine.moveTo(const Duration(seconds: 61));
      await until(() => engine.calls.contains('seek ${const Duration(seconds: 150)}'));
      expect(s.skipped?.segment.kind, SegmentKind.intro);
    });

    test('Skip automatically leaves the first episode played alone (unless asked)', () async {
      await lib.settings.video.setSkipping(intros: SkipMode.automatic, autoSeconds: 0);
      sideFile('Silo S01E01', [['intro', 60, 150]]);
      final s = start('Silo S01E01');
      await settle();
      engine.loaded();
      await until(() => s.segments.isNotEmpty);
      engine.moveTo(const Duration(seconds: 61));
      await settle();
      expect(s.skippable?.kind, SegmentKind.intro); // the button only
      expect(engine.calls, isNot(contains('seek ${const Duration(seconds: 150)}')));
    });

    test('no file: nothing changes', () async {
      final s = start('Silo S01E01');
      await settle();
      engine.loaded();
      engine.moveTo(const Duration(seconds: 70));
      await settle();
      expect(s.segments, isEmpty);
      expect(s.skippable, isNull);
    });
  });

  test('a video the engine can\'t open says so', () async {
    final s = start('Silo S01E01');
    await settle();
    engine.fail('unsupported format');
    expect(s.problem, contains('Can\'t play this video'));
    expect(s.opening, isFalse);
  });

  test('music starting pauses the video', () async {
    start('Silo S01E01');
    await settle();
    engine.loaded();
    expect(engine.isPlaying, isTrue);
    await musicEngine.playOrPause(); // the music starts
    await settle();
    expect(music.playing, isTrue);
    expect(engine.calls.last, 'pause');
    expect(engine.isPlaying, isFalse);
  });

  test('the speed chosen is used for the rest of the collection', () async {
    final s = start('Silo S01E01');
    await settle();
    await s.setSpeed(1.25);
    expect(engine.rate, 1.25);
    s.jump(forward: true);
    await settle();
    expect(engine.calls.last, 'rate 1.25');
  });

  // Shuffle (0.2.6): next, previous and Up next follow the shuffle's order, and it stops at its end.
  test('shuffled: next / previous and Up next go by the shuffle, and Stop shuffling goes back to the usual order', () async {
    final order = ['Silo S02E01', 'Silo S01E02', 'Silo S02E02', 'Silo S01E01'];
    final shuffle = VideoShuffle(collection: 'Silo', order: [for (final n in order) idOf(n)], label: 'Whole collection');
    final s = start('Silo S02E01', shuffle: shuffle);
    await settle();
    expect(s.neighbour(s.id, forward: false), isNull); // the shuffle's first
    s.jump(forward: true);
    await settle();
    expect(engine.openName, 'Silo S01E02');
    s.jump(forward: false);
    await settle();
    expect(engine.openName, 'Silo S02E01');

    // Up next after the end is the shuffle's next.
    s.goTo(idOf('Silo S02E02'));
    await settle();
    engine.loaded();
    engine.finish();
    expect(s.upNext?.id, idOf('Silo S01E01'));
    await until(() => engine.openName == 'Silo S01E01');
    // The last in the shuffle: no Up next, though S01E02 follows it in the collection.
    await settle();
    engine.loaded();
    engine.finish();
    expect(s.upNext, isNull);

    // Stop shuffling: the collection's own order from here.
    s.stopShuffle();
    expect(s.shuffle, isNull);
    expect(s.neighbour(s.id, forward: true)?.id, idOf('Silo S01E02'));
  });

  // 0.2.8, the user: Disney films (old AVIs) "play audio but are black screens, … don't load …
  // freeze on a fixed frame", though VLC plays them. On Android the chip can't show them; the app
  // decodes them in software and draws the picture.
  group('old formats and the video chip', () {
    setUp(VideoSession.forgetSoftwareFinds);
    final asked = <String>[];
    setUp(asked.clear);

    VideoSession startWith(String id, VideoDrawing drawing) => session = VideoSession(
          engine: engine,
          videos: videos,
          music: music,
          videoId: id,
          drawing: drawing,
          onNeedAppDrawing: asked.add,
          seeksTracked: true,
          upNextTick: const Duration(milliseconds: 1),
          tracksSettle: Duration.zero,
          openingTimeout: const Duration(seconds: 1),
        );

    late _FakeServer server;
    setUp(() => videos.remote = server = _FakeServer());

    void serverFilm(String codec, {List<String> subtitles = const []}) => videos.setServerVideos('s1', [
          VideoItem(
              id: 'jf:s1:film',
              path: 'jellyfin://s1/film.avi',
              title: 'A Goofy Movie',
              collection: 'A Goofy Movie',
              videoCodec: codec,
              subtitles: subtitles),
        ]);

    // 14 Nov 2026, the user: "Some videos don't show with the subtitles when they are turned on".
    // DVD and Blu-ray subtitles are pictures, which the TVs and phone can't draw themselves.
    test('picture subtitles on a TV: drawn in by the server, from where it was; Off goes back; remembered', () async {
      serverFilm('h264', subtitles: [
        'jfsub:{"i":3,"p":1,"e":1,"t":"English - PGSSUB","l":"eng"}',
        'jfsub:{"i":2,"f":"srt","e":1,"t":"English - SRT","l":"eng"}',
      ]);
      engine.options['hwdec-current'] = 'mediacodec';
      final s = startWith('jf:s1:film', VideoDrawing.chip);
      await settle();
      expect(server.asked, ['original']);
      final tracks = [
        const MediaTrack('1', codec: 'hdmv_pgs_subtitle', language: 'eng'),
        const MediaTrack('2', codec: 'subrip', language: 'eng', title: 'English'),
      ];
      engine.loaded(subtitles: tracks);
      await settle();
      // The player's own picture track would stay blank: offered as one the server draws instead.
      expect([for (final t in s.subtitleTracks) t.id], ['2', 'burn:3']);
      engine.moveTo(const Duration(minutes: 2));
      await s.chooseSubtitles(s.subtitleTracks.last);
      await settle();
      expect(server.asked, ['original', 'burn 3']);
      expect(engine.openPath, 'https://s1/film-burned.m3u8');
      engine.loaded(subtitles: const []);
      await settle();
      expect(s.sid, 'burn:3');
      expect(engine.calls.last, 'subtitles off'); // none of the player's on top

      // Off: back to the film as it is, from where it was.
      engine.moveTo(const Duration(minutes: 3));
      await s.chooseSubtitles(null);
      await settle();
      expect(server.asked.last, 'original');

      // Chosen again, then the film opened another time: drawn in straight away.
      engine.loaded(subtitles: tracks);
      await settle();
      await s.chooseSubtitles(s.subtitleTracks.firstWhere((t) => t.id == 'burn:3'));
      await settle();
      s.dispose();
      session = null;
      server.asked.clear();
      final again = startWith('jf:s1:film', VideoDrawing.chip);
      await settle();
      engine.loaded(subtitles: tracks);
      await settle();
      await until(() => server.asked.contains('burn 3'));
      expect(again.subtitleTracks.map((t) => t.id), contains('burn:3'));
    });

    test('on the PC the player draws picture subtitles itself: nothing changes', () async {
      serverFilm('h264', subtitles: ['jfsub:{"i":3,"p":1,"e":1,"t":"English - PGSSUB","l":"eng"}']);
      final s = startWith('jf:s1:film', VideoDrawing.none);
      await settle();
      engine.loaded(subtitles: const [MediaTrack('1', codec: 'hdmv_pgs_subtitle', language: 'eng')]);
      await settle();
      expect([for (final t in s.subtitleTracks) t.id], ['1']);
    });

    /// An old-format server film downloaded as it is (the original): a file on this device.
    String oldFile({bool original = true}) {
      serverFilm('mpeg4');
      videos.downloadedCopy = (v) => VideoAddress(p.join(dir.path, 'film.avi'), original: original);
      return 'jf:s1:film';
    }

    /// Plays on a little more than a second, in small steps: it's moving.
    void playOn() {
      engine.loaded();
      for (final ms in [500, 1000, 1600, 2000]) {
        engine.moveTo(Duration(milliseconds: ms));
      }
    }

    test('an old format from a server: the server\'s converted copy straight away, drawn from the chip', () async {
      expect(isOldVideoFormat('msmpeg4v3'), isTrue);
      expect(isOldVideoFormat('MPEG4'), isTrue);
      expect(isOldVideoFormat('h264'), isFalse);
      expect(isOldVideoFormat(null), isFalse);
      serverFilm('msmpeg4v3');
      startWith('jf:s1:film', VideoDrawing.chip);
      await settle();
      expect(asked, isEmpty);
      // Only its address was asked for, not opened: the converted copy is the one played.
      expect(server.asked, ['original', 'converted']);
      expect(engine.calls.where((c) => c.startsWith('open')), hasLength(1));
      expect(engine.openPath, 'https://s1/film-converted.m3u8');
    });

    test('an old file from the chip: the page is asked to let the app draw it; nothing is opened', () async {
      final id = oldFile();
      startWith(id, VideoDrawing.chip);
      await settle();
      expect(asked, [id]);
      expect(engine.calls.where((c) => c.startsWith('open')), isEmpty);
    });

    test('the app drawing: an old file is decoded in software, anything else as usual', () async {
      final id = oldFile();
      final s = startWith(id, VideoDrawing.app);
      await settle();
      expect(asked, isEmpty);
      expect(engine.options['hwdec'], 'no');
      expect(s.software, isTrue);
      s.dispose();
      session = null;
      final t = startWith(idOf('Silo S01E02'), VideoDrawing.app);
      await settle();
      expect(engine.options['hwdec'], 'auto-safe');
      expect(t.software, isFalse);
    });

    test('a downloaded smaller copy (the server converted it): played as usual', () async {
      final id = oldFile(original: false);
      startWith(id, VideoDrawing.app);
      await settle();
      expect(asked, isEmpty);
      expect(server.asked, isEmpty);
      expect(engine.options['hwdec'], 'auto-safe');
    });

    test('a PC (no chip): an old file plays as it is', () async {
      final id = oldFile();
      startWith(id, VideoDrawing.none);
      await settle();
      expect(asked, isEmpty);
      expect(engine.options.containsKey('hwdec'), isFalse);
    });

    test('a server film that won\'t show from the chip: the converted copy, from where it got to; the message goes once it moves', () async {
      serverFilm('h264');
      engine.options['hwdec-current'] = '';
      startWith('jf:s1:film', VideoDrawing.chip);
      await settle();
      expect(server.asked, ['original']);
      playOn();
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(asked, isEmpty);
      expect(server.asked, ['original', 'converted']);
      expect(engine.openPath, 'https://s1/film-converted.m3u8');
      // The converted copy said something but plays on: no message left over it.
      engine.fail('Could not open codec.');
      await settle();
      expect(session!.problem, isNotNull);
      playOn();
      await settle();
      expect(session!.problem, isNull);
    });

    test('sound but no picture from the chip: the app is asked to draw it, and next time it goes straight there', () async {
      final id = idOf('Silo S01E01');
      engine.options['hwdec-current'] = ''; // the engine decodes it itself: nothing from the chip
      startWith(id, VideoDrawing.chip);
      await settle();
      playOn();
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(asked, [id]);
      session!.dispose();
      session = null;
      asked.clear();
      startWith(id, VideoDrawing.chip);
      await settle();
      expect(asked, [id]); // straight away this time
    });

    test('the chip decoding it: left alone', () async {
      final id = idOf('Silo S01E01');
      engine.options['hwdec-current'] = 'mediacodec';
      startWith(id, VideoDrawing.chip);
      await settle();
      playOn();
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      expect(asked, isEmpty);
    });

    test('the clock jumping on its own: the app is asked to draw it; the viewer\'s skips don\'t count', () async {
      final id = idOf('Silo S01E01');
      engine.options['hwdec-current'] = 'mediacodec';
      startWith(id, VideoDrawing.chip);
      await settle();
      playOn();
      // Skips the viewer asked for.
      await engine.seek(const Duration(minutes: 5));
      for (final at in [5, 9, 2, 14]) {
        engine.moveTo(Duration(minutes: at));
      }
      await settle();
      expect(asked, isEmpty);
      // Jumps nobody asked for.
      engine.lastSeek = DateTime.now().subtract(const Duration(seconds: 10));
      for (final at in [20, 3, 30, 7]) {
        engine.moveTo(Duration(minutes: at));
      }
      await settle();
      expect(asked, [id]);
    });
  });
}

/// A server that hands out its original or its converted copy (0.2.8).
class _FakeServer implements RemoteVideoSource {
  final asked = <String>[];
  List<VideoSegment>? segments;
  @override
  Future<List<VideoSegment>?> segmentsFor(VideoItem v) async => segments;
  @override
  Future<VideoAddress?> streamFor(VideoItem v, {bool converted = false, Duration? start, int? burnSubtitle}) async {
    if (burnSubtitle != null) {
      asked.add('burn $burnSubtitle');
      return VideoAddress('https://s1/film-burned.m3u8', remote: true, converted: true, startsAt: start, burnedSubtitle: burnSubtitle);
    }
    asked.add(converted ? 'converted' : 'original');
    return converted
        ? VideoAddress('https://s1/film-converted.m3u8', remote: true, converted: true, startsAt: start)
        : const VideoAddress('https://s1/film.avi', remote: true);
  }

  @override
  String? problemFor(VideoItem v) => null;
  @override
  String? serverNameOf(VideoItem v) => 'Test server';
  @override
  void started(VideoItem v, Duration at, {bool converted = false}) {}
  @override
  void progress(VideoItem v, Duration at, Duration length, {required bool paused}) {}
  @override
  void stopped(VideoItem v, Duration at, Duration length) {}
  @override
  void watchedChanged(Iterable<VideoItem> list, bool watched) {}
}

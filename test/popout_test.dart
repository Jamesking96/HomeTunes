// Tests for the pop-out player (Part 9 step 4, 19 Dec 2026): the main window's stand-in engine
// (services/engine/popout_video_engine.dart) and what the pop-out window is told when it starts.
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/engine/popout_video_engine.dart';
import 'package:hometunes/services/engine/video_engine.dart';
import 'package:hometunes/state/popout_controller.dart';

void main() {
  group('the pop-out engine', () {
    test('commands go to the pop-out window', () async {
      final sent = <(String, Object?)>[];
      final e = PopoutVideoEngine((name, args) async {
        sent.add((name, args));
        return name == 'getOption' ? 'yes' : null;
      });
      await e.open('C:/v.mkv', start: const Duration(seconds: 90), headers: {'a': 'b'});
      await e.seek(const Duration(seconds: 5));
      await e.setVolume(40);
      await e.setSubtitleTrack('no');
      expect(await e.getOption('sub-visibility'), 'yes');
      expect(sent.map((s) => s.$1), ['open', 'seek', 'volume', 'subtitles', 'getOption']);
      expect(sent.first.$2, {'path': 'C:/v.mkv', 'startMs': 90000, 'headers': {'a': 'b'}});
      expect(e.position, const Duration(seconds: 5));
      expect(e.volume, 40);
      expect(e.lastSeek, isNotNull);
    });

    test('what the pop-out reports comes out as the player\'s own news', () async {
      final e = PopoutVideoEngine((_, _) async => null);
      final positions = <Duration>[], playing = <bool>[], done = <bool>[];
      var tracks = 0;
      e.positionStream.listen(positions.add);
      e.playingStream.listen(playing.add);
      e.completedStream.listen(done.add);
      e.tracksStream.listen((_) => tracks++);
      e.handleEvent('duration', 1200000);
      e.handleEvent('position', 3000);
      e.handleEvent('playing', true);
      e.handleEvent('tracks', {
        'audio': [trackToMap(const MediaTrack('1', language: 'jpn', channels: '2'))],
        'subtitles': [trackToMap(const MediaTrack('2', language: 'eng', title: 'Signs'))],
      });
      e.handleEvent('completed', true);
      await pumpEventQueue();
      expect(positions, [const Duration(seconds: 3)]);
      expect(playing, [true]);
      expect(done, [true]);
      expect(tracks, 1);
      expect(e.audioTracks.single.language, 'jpn');
      expect(e.subtitleTracks.single.title, 'Signs');
      expect(e.duration, const Duration(minutes: 20));
      expect(e.position, e.duration, reason: 'finished: at the end');
      expect(e.isPlaying, isFalse);
    });

    test('a pop-out that has gone is no trouble', () async {
      final e = PopoutVideoEngine((_, _) async => throw StateError('gone'));
      await e.play();
      await e.dispose();
      e.handleEvent('position', 5); // after closing: ignored
      await e.pause();
    });
  });

  group('what the pop-out window is told', () {
    test('goes there and back', () {
      const start = PopoutStart(title: 'S01E01 · Pilot', aspect: 1.85, bounds: [10, 20, 480, 260]);
      final back = PopoutStart.decode(start.encode())!;
      expect(back.title, 'S01E01 · Pilot');
      expect(back.aspect, 1.85);
      expect(back.bounds, [10, 20, 480, 260]);
      expect(PopoutStart.decode(const PopoutStart().encode())!.bounds, isNull);
    });

    test('the main window (no arguments) is not a pop-out', () {
      expect(PopoutStart.decode(''), isNull);
      expect(PopoutStart.decode('{"x":1}'), isNull);
      expect(PopoutStart.decode('{"popout":1,"uri":"old trial"}'), isNull);
    });
  });
}

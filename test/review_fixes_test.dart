// The code reviews of 0.2.28 (23 Dec 2026), fixed in 0.2.30: what each one did wrong, checked from the
// outside. Every test here fails on 0.2.28.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/app_backup.dart';
import 'package:hometunes/services/music_info.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/video_nfo.dart';
import 'package:hometunes/services/video_scanner.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/player_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/state/video_session.dart';
import 'package:path/path.dart' as p;

import 'fake_audio_engine.dart';
import 'fake_video_engine.dart';

/// Opens slowly: the file before plays on meanwhile, as the real engine does with a slow server.
class SlowEngine extends FakeVideoEngine {
  Completer<void>? gate;
  @override
  Future<void> open(String path, {Duration? start, Map<String, String>? headers}) async {
    await gate?.future;
    return super.open(path, start: start, headers: headers);
  }
}

void main() {
  late Directory dir;
  late Storage storage;
  late LibraryModel lib;
  late VideoLibraryModel videos;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_review');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    lib = LibraryModel(storage);
    videos = VideoLibraryModel(storage, lib);
  });
  tearDown(() async {
    await videos.settle();
    videos.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  File video(String rel, {int size = 1}) => File(p.joinAll([dir.path, 'vids', ...rel.split('/')]))
    ..createSync(recursive: true)
    ..writeAsBytesSync(List.filled(size, 1));
  String idOf(String name) => videos.videos.firstWhere((v) => p.basenameWithoutExtension(v.path) == name).id;

  group('1: merging an everything backup', () {
    test('keeps the profile\'s places and edits, and joins the shared things', () async {
      final mine = storage.forProfile('p1');
      await storage.write('videos.json', {
        'videos': <Object>[],
        'groups': [
          {'id': 'g1', 'name': 'Heists', 'keys': ['heat'], 'createdMs': 5},
        ],
        'groupsDismissed': ['a'],
        'foundGenres': {'heat': {'genre': 'Crime', 'source': 'iTunes', 'at': 7}},
      });
      await mine.write('video_edits.json', {'edits': {'jf:s1:a': {'title': 'Mine'}}});
      await mine.write('video_places.json', {'places': {'jf:s1:a': {'positionMs': 9, 'watched': true, 'updatedMs': 9}}});
      await AppBackup.restore(
          storage,
          const BackupContents(files: {
            'videos.json': {
              'videos': <Object>[],
              'groups': [
                {'id': 'g2', 'name': 'Space', 'keys': ['dune'], 'createdMs': 6},
              ],
              'groupsDismissed': ['b'],
            },
          }, art: {}),
          merge: true,
          onlyShared: true);
      final shared = await storage.read('videos.json') as Map;
      expect(shared.keys, isNot(contains('places')));
      expect(shared.keys, isNot(contains('edits')));
      expect([for (final g in shared['groups'] as List) (g as Map)['name']], containsAll(['Heists', 'Space']));
      expect(shared['groupsDismissed'], containsAll(['a', 'b']));
      expect(shared['foundGenres'], contains('heat'));
      final model = VideoLibraryModel(storage, lib, personal: mine);
      addTearDown(model.dispose);
      await model.load();
      expect(model.placeOf('jf:s1:a')?.watched, isTrue);
      expect(model.editOf('jf:s1:a')?.title, 'Mine');
    });

    test('an older backup\'s merge keeps show details the user changed', () async {
      await storage.write('videos.json', {'videos': <Object>[]});
      await storage.write('video_edits.json', {
        'showInfoEdits': {'silo': {'tagline': 'Down below'}},
      });
      await AppBackup.restore(storage, const BackupContents(files: {'videos.json': {'videos': <Object>[]}}, art: {}), merge: true);
      expect((await storage.read('videos.json') as Map)['showInfoEdits'], contains('silo'));
    });
  });

  group('2: videos that aren\'t seen at a scan', () {
    test('one that comes back has its place again', () async {
      final f = video('Films/Heat.mkv', size: 4000);
      video('Films/Dune.mkv', size: 5000);
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
      final id = idOf('Heat');
      videos.savePlace(id, const Duration(minutes: 5), const Duration(minutes: 90));
      f.renameSync(p.join(dir.path, 'away.mkv'));
      await videos.scan();
      expect(videos.byId(id), isNull);
      File(p.join(dir.path, 'away.mkv')).renameSync(f.path);
      await videos.scan();
      expect(videos.placeOf(id)?.position, const Duration(minutes: 5));
    });

    test('one that\'s moved or renamed takes its place and edits along', () async {
      video('Films/Heat.mkv', size: 4000);
      final big = video('Films/Dune.mkv', size: (1 << 20) + 7);
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
      videos.savePlace(idOf('Heat'), const Duration(minutes: 5), const Duration(minutes: 90));
      await videos.setEdit(idOf('Dune'), const VideoEdit(title: 'Dune (mine)'));
      final to = Directory(p.join(dir.path, 'vids', 'Old', 'Films'))..createSync(recursive: true);
      File(p.join(dir.path, 'vids', 'Films', 'Heat.mkv')).renameSync(p.join(to.path, 'Heat.mkv'));
      big.renameSync(p.join(p.dirname(big.path), 'Dune Part One.mkv'));
      await videos.scan();
      expect(videos.placeOf(idOf('Heat'))?.position, const Duration(minutes: 5));
      expect(videos.editOf(idOf('Dune Part One'))?.title, 'Dune (mine)');
    });

    test('a server library that\'s left out and put back', () {
      const v = VideoItem(id: 'jf:s:1', path: 'jellyfin://s/1.mkv', title: 'A', collection: 'A');
      videos.setServerVideos('s', [v]);
      videos.savePlace(v.id, const Duration(minutes: 5), const Duration(minutes: 90));
      videos.setServerVideos('s', const []);
      videos.setServerVideos('s', [v]);
      expect(videos.placeOf(v.id)?.position, const Duration(minutes: 5));
    });
  });

  test('3: while the next episode opens, the last one\'s end isn\'t taken for its own', () async {
    video('TV/Silo/Season 1/Silo S01E01.mkv');
    video('TV/Silo/Season 1/Silo S01E02.mkv');
    await lib.addVideoFolder(p.join(dir.path, 'vids'));
    await videos.scan();
    final engine = SlowEngine();
    final music = PlayerModel(lib, engine: FakeAudioEngine());
    final s = VideoSession(engine: engine, videos: videos, music: music, videoId: idOf('Silo S01E01'), tracksSettle: Duration.zero);
    await pumpEventQueue();
    engine.loaded();
    engine.moveTo(const Duration(minutes: 19, seconds: 50));
    engine.gate = Completer();
    s.jump(forward: true);
    await pumpEventQueue();
    final next = idOf('Silo S01E02');
    engine.moveTo(const Duration(minutes: 19, seconds: 55));
    engine.setPlaying(false); // saves the place
    engine.finish();
    expect(videos.placeOf(next), isNull);
    expect(videos.placeOf(idOf('Silo S01E01'))?.watched, isTrue);
    engine.gate!.complete();
    await pumpEventQueue();
    engine.loaded();
    engine.moveTo(const Duration(seconds: 40));
    s.savePlace();
    expect(videos.placeOf(next)?.position, const Duration(seconds: 40));
    s.dispose();
    music.dispose();
  });

  test('13: subtitles go with their own film or episode', () {
    final files = [
      for (final n in ['Toy Story.mkv', 'Toy Story 2.mkv', 'Toy Story.en.srt', 'Toy Story 2.en.srt', 'Episode 1.mkv', 'Episode 1.srt', 'Episode 10.srt'])
        File(p.join(dir.path, n)),
    ];
    List<String> of(String v) => [for (final s in findSubtitles(p.join(dir.path, v), (d) => p.equals(d, dir.path) ? files : const [])) p.basename(s)];
    expect(of('Toy Story.mkv'), ['Toy Story.en.srt']);
    expect(of('Toy Story 2.mkv'), ['Toy Story 2.en.srt']);
    expect(of('Episode 1.mkv'), ['Episode 1.srt']);
  });

  test('C: track numbers for titles in any alphabet, each track once', () {
    const tracks = [TrackInfo(1, 1, '春の歌'), TrackInfo(1, 2, 'Песня'), TrackInfo(1, 3, 'Song'), TrackInfo(1, 4, 'Song (Live)')];
    final m = MusicInfoSearch.matchTracks(['Песня', '春の歌', 'Song (Live)', 'Song', '…'], tracks);
    expect([for (final t in m) t?.number], [2, 1, 4, 3, null]);
  });

  group('D: .nfo files', () {
    test('one that holds two episodes is left as it is, and says so', () {
      const text = '<episodedetails>\n  <title>One</title>\n</episodedetails>\n<episodedetails>\n  <title>Two</title>\n</episodedetails>\n';
      final f = File(p.join(dir.path, 'S01E01-E02.nfo'))..writeAsStringSync(text);
      final errors = writeNfoFiles([NfoJob(f.path, 'episodedetails', const {'title': 'New'})]);
      expect(f.readAsStringSync(), text);
      expect(errors.single, contains('more than one episode'));
    });

    test('changing the cast keeps the photos of those who stay', () {
      const text = '<movie>\n  <actor>\n    <name>Ann</name>\n    <role>Kay</role>\n    <thumb>ann.jpg</thumb>\n  </actor>\n'
          '  <actor>\n    <name>Bob</name>\n    <thumb>bob.jpg</thumb>\n  </actor>\n</movie>\n';
      final out = updateNfo(text, 'movie', const {'actor': 'Ann\tQueen\nCy\tKing'});
      expect(out, contains('ann.jpg'));
      expect(out, contains('<role>Queen</role>'));
      expect(out, isNot(contains('Bob')));
      expect(parseNfo(out).info!.cast.map((c) => '${c.name}/${c.role}'), ['Ann/Queen', 'Cy/King']);
    });
  });
}

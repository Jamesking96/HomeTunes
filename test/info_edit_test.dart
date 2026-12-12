// Editing ratings and extra details (Part 7 step 3, 12 Dec 2026): an edit keeps only what was
// changed and what was emptied on purpose; a film's is on its video, a show's on the collection
// (and follows a rename); both are written into .nfo files, leaving the rest of the file alone.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/video_nfo.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:path/path.dart' as p;

void main() {
  test('InfoEdit: what changed, what was emptied, applied on top of what the file says', () {
    const found = VideoInfo(audience: 7.1, tagline: 'Old line', studios: ['A'], cast: [CastMember('X', role: 'Y')]);
    final typed = const VideoInfo(audience: 8.0, studios: ['A'], cast: [CastMember('X', role: 'Y')], directors: ['Someone']);
    final e = InfoEdit.fromForm(found, typed);
    expect(e.changed, {'audience', 'tagline', 'directors'});
    expect(e.cleared, {'tagline'});
    final now = e.apply(found)!;
    expect(now.audience, 8.0);
    expect(now.tagline, isNull);
    expect(now.studios, ['A']);
    expect(now.directors, ['Someone']);
    // A file that changes later shows through where the user didn't change anything.
    expect(e.apply(const VideoInfo(audience: 6.0, studios: ['B']))!.studios, ['B']);
    expect(InfoEdit.fromJson(e.toJson())!.toJson(), e.toJson());
    expect(InfoEdit.fromForm(found, found).isEmpty, isTrue);
  });

  test('a video edit carries it, and keeps it through videos.json', () {
    const v = VideoItem(id: 'a', path: '/a.mkv', title: 'A', collection: 'A', info: VideoInfo(audience: 5.0));
    final edit = VideoEdit(info: InfoEdit.fromForm(v.info, const VideoInfo(audience: 9.0, tagline: 'Hi')));
    expect(edit.applyTo(v).info!.audience, 9.0);
    expect(VideoEdit.fromJson(edit.toJson()).applyTo(v).info!.tagline, 'Hi');
    expect(const VideoEdit().merge(year: 2000).merge(info: edit.info).applyTo(v).info!.audience, 9.0);
  });

  test('.nfo fields: only what changed, Jellyfin style, and the rest of the file kept', () {
    const before = '''<movie>
  <title>The Thing</title>
  <ratings>
    <rating name="imdb" max="10" default="true"><value>8.2</value></rating>
  </ratings>
  <studio>Universal</studio>
  <writer>Bill Lancaster</writer>
  <actor><name>Kurt Russell</name><role>MacReady</role><thumb>x.jpg</thumb></actor>
  <director>John Carpenter</director>
</movie>''';
    const info = VideoInfo(audience: 9.0, critics: 85, studios: ['Universal', 'Turman-Foster'], writers: ['Bill Lancaster', 'J. W. Campbell']);
    final out = updateNfo(before, 'movie', nfoInfoFields({'audience', 'studios', 'writers'}, info));
    final back = parseNfo(out).info!;
    expect(back.audience, 9.0);
    expect(back.critics, 85);
    expect(out, isNot(contains('<ratings>')));
    expect(back.studios, ['Universal', 'Turman-Foster']);
    expect(back.writers, ['Bill Lancaster', 'J. W. Campbell']);
    expect(out, isNot(contains('<writer>')));
    // Not changed: left exactly as they were.
    expect(out, contains('<thumb>x.jpg</thumb>'));
    expect(back.directors, ['John Carpenter']);
    final cast = updateNfo(out, 'movie', nfoInfoFields({'cast'}, const VideoInfo(cast: [CastMember('A B', role: 'C'), CastMember('D')])));
    expect(parseNfo(cast).info!.cast.map((c) => '${c.name}/${c.role}'), ['A B/C', 'D/null']);
  });

  group('the model', () {
    late Directory dir;
    late Storage storage;
    late LibraryModel lib;
    late VideoLibraryModel videos;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('hometunes_info_edit');
      storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
      for (final rel in ['TV/Silo/Season 1/Silo S01E01.mkv', 'TV/Silo/Season 1/Silo S01E02.mkv', 'Films/Heat (1995)/Heat (1995).mkv']) {
        File(p.joinAll([dir.path, 'vids', ...rel.split('/')]))
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync([1]);
      }
      File(p.join(dir.path, 'vids', 'TV', 'Silo', 'tvshow.nfo'))
          .writeAsStringSync('<tvshow><title>Silo</title><rating>8.1</rating><studio>AMC</studio></tvshow>');
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
    });
    tearDown(() async {
      await videos.settle();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a show\'s details: changed, kept after a rename and a restart, and written to tvshow.nfo', () async {
      final silo = videos.collectionNamed('Silo')!;
      expect(videos.collectionInfo(silo)!.audience, 8.1);
      await videos.setCollectionInfo(silo, const VideoInfo(audience: 9.2, studios: ['AMC'], tagline: 'Down here'));
      expect(videos.collectionInfo(videos.collectionNamed('Silo')!)!.audience, 9.2);
      expect(videos.collectionInfoAsFound(videos.collectionNamed('Silo')!)!.audience, 8.1);
      await videos.editCollection(videos.collectionNamed('Silo')!, name: 'Silo (2023)');
      expect(videos.collectionInfo(videos.collectionNamed('Silo (2023)')!)!.tagline, 'Down here');
      final r = await videos.saveNfoFiles(videos.collectionNamed('Silo (2023)')!.videos);
      expect(r.errors, isEmpty);
      final show = readNfo(p.join(dir.path, 'vids', 'TV', 'Silo', 'tvshow.nfo'))!.info!;
      expect(show.audience, 9.2);
      expect(show.tagline, 'Down here');
      expect(show.studios, ['AMC']);
      await videos.settle();
      final again = VideoLibraryModel(storage, lib);
      await again.load();
      expect(again.collectionInfo(again.collectionNamed('Silo (2023)')!)!.audience, 9.2);
      await again.settle();
    });

    test('a film\'s details go on its video; emptying the boxes back to what was found removes the edit', () async {
      final heat = videos.collectionNamed('Heat')!;
      await videos.setCollectionInfo(heat, const VideoInfo(audience: 8.3, directors: ['Michael Mann']));
      final v = videos.collectionNamed('Heat')!.main.single;
      expect(v.info!.directors, ['Michael Mann']);
      expect(videos.editOf(v.id)!.info!.changed, {'audience', 'directors'});
      await videos.setCollectionInfo(videos.collectionNamed('Heat')!, VideoInfo.none);
      expect(videos.editOf(v.id), isNull);
      expect(videos.collectionInfo(videos.collectionNamed('Heat')!), isNull);
    });
  });
}

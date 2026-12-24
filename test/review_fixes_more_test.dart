// The code reviews of 0.2.28, fixed in 0.2.30: the ones that need something new to be checked.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/download.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/track_matching.dart';
import 'package:hometunes/state/downloads_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/profiles_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:path/path.dart' as p;

import 'fake_download_engine.dart';

void main() {
  late Directory dir;
  late Storage storage;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_review2');
    storage = Storage.at(dir);
    Storage.readRetry = const Duration(milliseconds: 1);
  });
  tearDown(() async {
    Storage.debugBeforeRead = null;
    DownloadsModel.folderExists = (f) => Directory(f).existsSync();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('B: a data file that can\'t be opened', () {
    test('for a moment: it\'s tried again', () async {
      await storage.write('playlists.json', {'liked': ['a']});
      var tries = 0;
      Storage.debugBeforeRead = (_) {
        if (++tries < 3) throw const FileSystemException('busy');
      };
      expect(await storage.read('playlists.json'), {'liked': ['a']});
      expect(storage.problems, isEmpty);
    });

    test('at all: it\'s left alone, never saved over, and the user is told', () async {
      await storage.write('playlists.json', {'liked': ['a']});
      Storage.debugBeforeRead = (_) => throw const FileSystemException('busy');
      expect(await storage.read('playlists.json'), isNull);
      expect(await storage.write('playlists.json', {'liked': <String>[]}), isFalse);
      expect(storage.problems.single, contains('couldn\'t be opened'));
      Storage.debugBeforeRead = null;
      expect(await storage.read('playlists.json'), {'liked': ['a']});
      expect(await storage.write('playlists.json', {'liked': ['b']}), isTrue);
    });
  });

  test('4: the other profiles\' things follow files that moved', () async {
    await storage.write('profiles.json', {
      'on': true,
      'last': 'p1',
      'profiles': [
        {'id': 'p1', 'name': 'Sam', 'colour': 1},
        {'id': 'p2', 'name': 'Kim', 'colour': 2},
      ],
    });
    final kim = storage.forProfile('p2');
    await kim.write('playlists.json', {
      'liked': ['local:/old/a.mp3', 'server:1'],
    });
    await kim.write('edits.json', {'local:/old/a.mp3': {'title': 'Mine'}});
    final profiles = ProfilesModel(storage);
    await profiles.load();
    addTearDown(profiles.dispose);
    expect(profiles.on, isTrue);
    expect(await profiles.idsUsedByOthers(), {'local:/old/a.mp3'});
    await profiles.followMoves({'local:/old/a.mp3': 'local:/new/a.mp3'});
    expect((await kim.read('playlists.json') as Map)['liked'], ['local:/new/a.mp3', 'server:1']);
    expect(await kim.read('edits.json'), {'local:/new/a.mp3': {'title': 'Mine'}});
  });

  test('2: only sure matches count as a moved video', () {
    VideoItem v(String path, int size) => VideoItem(id: VideoItem.idFor(path), path: path, title: 'x', collection: 'x', sizeBytes: size);
    Map<String, String> match(List<VideoItem> gone, List<VideoItem> added) => matchMovedVideos({for (final g in gone) g.id: g}, added);
    // Another show's episode with the same name and folder name isn't it.
    expect(match([v('/a/Silo/Season 1/E1.mkv', 10)], [v('/a/Dark/Season 1/E1.mkv', 20)]), isEmpty);
    // Two that could be it: neither.
    expect(match([v('/a/E1.mkv', 10)], [v('/b/E1.mkv', 10), v('/c/E1.mkv', 10)]), isEmpty);
    expect(match([v('/a/E1.mkv', 10)], [v('/b/E1.mkv', 10)]), hasLength(1));
    // Only its id is left (it went some scans ago): the last three parts of its path must match.
    expect(matchMovedVideos({'video:/a/Season 1/E1.mkv': null}, [v('/b/Season 1/E1.mkv', 10)]), isEmpty);
    expect(matchMovedVideos({'video:D:\\TV\\Silo\\Season 1\\E1.mkv': null}, [v('E:\\TV\\Silo\\Season 1\\E1.mkv', 10)]), hasLength(1));
  });

  test('5: downloads stay while their drive is away', () async {
    final lib = LibraryModel(storage);
    final videos = VideoLibraryModel(storage, lib);
    const v = VideoItem(id: 'jf:den:ep1', path: 'jellyfin://den/ep1.mkv', title: 'One', collection: 'Silo');
    videos.setServerVideos('den', const [v]);
    final away = p.join(dir.path, 'usb');
    Directory(away).createSync();
    final file = File(p.join(away, 'videos', 'ep1.mkv'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
    Future<DownloadsModel> make() async {
      final m = DownloadsModel(
          storage: storage, library: lib, playlists: PlaylistsModel(storage), videos: videos, engine: FakeEngine(), sources: FakeSources());
      await m.load();
      await m.start();
      return m;
    }

    final first = await make();
    await first.setFolder(away);
    first.download([DownloadItem.video(v)], const DownloadQuality.original());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await (first.engine as FakeEngine).finish(v.id, bytes: 1);
    expect(first.isDownloaded(v.id), isTrue);
    final path = first.entryOf(v.id)!.file!;
    await Future<void>.delayed(const Duration(milliseconds: 2200)); // its save
    first.dispose();
    file.deleteSync();

    // Unplugged: neither the folder nor its drive is there.
    final kept = File(path).readAsBytesSync();
    File(path).deleteSync();
    DownloadsModel.folderExists = (_) => false;
    final dl = await make();
    if (Platform.isWindows) {
      expect(dl.folderAway, isTrue);
      expect(dl.isDownloaded(v.id), isTrue);
      expect(dl.fileFor(v.id), isNull); // streams meanwhile
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((dl.engine as FakeEngine).jobs, isEmpty);
      expect(dl.status, contains('Can\'t reach the downloads folder'));
      // Back again.
      File(path)
        ..createSync(recursive: true)
        ..writeAsBytesSync(kept);
      DownloadsModel.folderExists = (f) => Directory(f).existsSync();
      expect(dl.fileFor(v.id), path);
    }
    dl.dispose();
    await videos.settle();
    videos.dispose();
  });
}

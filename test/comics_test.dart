// The Digital Books tab (step 1, 24 Dec 2026): series, numbers and order from the kinds of file names the
// user's library has; reading a pretend Jellyfin's Books library (folders, covers, an EPUB left
// out, switching off); what's finished and favourites being kept; the tab and a series' page; and
// the phone's bar, where Settings moved to a cog on Home.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/comic.dart';
import 'package:hometunes/models/download.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/system_backup.dart';
import 'package:hometunes/state/comic_names.dart';
import 'package:hometunes/state/comics_model.dart';
import 'package:hometunes/state/downloads_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/server_comics.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/comic_series_screen.dart';
import 'package:hometunes/ui/screens/comics_screen.dart';
import 'package:hometunes/ui/screens/downloads_screen.dart';
import 'package:hometunes/ui/screens/search_screen.dart';
import 'package:hometunes/ui/shell.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/widgets/comic_card.dart';
import 'package:hometunes/ui/widgets/jump_back_in.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import 'comic_file_test.dart' show zip;
import 'fake_download_engine.dart';

List<ComicBook> folder(String name, List<String> files) =>
    [for (final f in files) comicBook(id: 'jfc:s:$name/$f', file: f, folder: name, folderKey: 's|$name')];

String two(int n) => '$n'.padLeft(2, '0');
String three(int n) => '$n'.padLeft(3, '0');

class FakeServer {
  final requests = <http.Request>[];
  bool listsFolders = true;

  /// Another volume, added to the server later.
  bool more = false;

  /// What the server has about each book; a post is kept as Jellyfin does.
  final userData = <String, Map<String, dynamic>>{};
  bool keepsPlaces = true, marksFail = false, down = false;
  Iterable<http.Request> get marks => requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/UserData'));
  late final client = MockClient((r) async {
    requests.add(r);
    if (down) throw http.ClientException('No route to host');
    final path = r.url.path, q = r.url.queryParameters;
    http.Response json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});
    if (path == '/Users/AuthenticateByName') {
      return json({'AccessToken': 'tok1', 'User': {'Id': 'user1'}, 'ServerId': 'srv'});
    }
    if (!(r.headers['Authorization'] ?? '').contains('tok1')) return http.Response('', 401);
    if (path == '/UserViews') {
      return json({
        'Items': [
          {'Id': 'books', 'Name': 'Books', 'CollectionType': 'books'},
        ]
      });
    }
    if (RegExp(r'^/UserItems/(\w+)/UserData$').firstMatch(path) case final m?) {
      if (marksFail) return http.Response('', 500);
      final data = userData[m[1]!] ??= {'Played': false, 'PlaybackPositionTicks': 0};
      if (r.method == 'POST') {
        data.addAll((jsonDecode(r.body) as Map).cast<String, dynamic>());
        if (!keepsPlaces) data['PlaybackPositionTicks'] = 0;
      }
      return json(data);
    }
    Map<String, dynamic> book(String id, String file, String parent, {bool cover = true}) => {
          'Id': id,
          'Type': 'Book',
          'Name': file.split('.').first,
          'Path': '/media/Books/$file',
          'ParentId': parent,
          'DateCreated': '2026-12-10T09:40:43.0000000Z',
          'ImageTags': {if (cover) 'Primary': 'tag$id'},
          'UserData': userData[id] ?? {'Played': false, 'PlaybackPositionTicks': 0},
        };
    if (path == '/Items' && q['parentId'] == 'books') {
      final items = switch (q['includeItemTypes']) {
        'Folder' => [
            if (listsFolders) {'Id': 'f1', 'Type': 'Folder', 'Name': 'Night Harbour', 'ParentId': 'books'},
          ],
        'Book' => [
            if (more) book('b5', 'Night Harbour/Night Harbour v03.cbz', 'f1'),
            book('b2', 'Night Harbour/Night Harbour v02.cbz', 'f1'),
            book('b1', 'Night Harbour/Night Harbour v01.cbz', 'f1'),
            book('b3', 'Paper Moon by A Writer CBR/Paper Moon by A Writer.cbr', 'books', cover: false),
            book('b4', 'Night Harbour/The Novel.epub', 'f1'),
          ],
        _ => <Map<String, dynamic>>[],
      };
      return json({'Items': items, 'TotalRecordCount': items.length});
    }
    if (path.contains('/Images/')) {
      return http.Response.bytes([0xFF, 0xD8, 0xFF, 1, 2], 200, headers: {'content-type': 'image/jpeg'});
    }
    return http.Response('', 404);
  });
}

void main() {
  group('names', () {
    void check(String file, String prefix, double? number, ComicUnit? unit, String title, [int? year]) {
      final n = parseComicName(file);
      expect((n.prefix, n.number, n.unit, n.title, n.year), (prefix, number, unit, title, year), reason: file);
    }

    test('the number, what it counts, and the title', () {
      check('High_School_Of_The_Deep_Chp-001.cbr', 'High School Of The Deep', 1, ComicUnit.chapter, '');
      check('Iron Lantern v01 (2021) (Digital).cbz', 'Iron Lantern', 1, ComicUnit.volume, '', 2021);
      check('Iron Lantern Embers 047 - Season End.cbz', 'Iron Lantern Embers', 47, ComicUnit.issue,
          'Season End');
      check('Nightwarden 021 - Season of Salt 00 (1990) (digital).cbr', 'Nightwarden', 21, ComicUnit.issue, 'Season of Salt 00', 1990);
      check('57 - The Quiet Ones (1).cbz', '', 57, ComicUnit.issue, 'The Quiet Ones (1)');
      check('70 - Chapter 1 - Which Happens at Dawn.cbz', '', 70, ComicUnit.issue, 'Chapter 1 - Which Happens at Dawn');
      check('Dusk - The High Cost Of Candles - 003.cbr', 'Dusk - The High Cost Of Candles', 3, ComicUnit.issue, '');
      check('K for Kestrel 01 (1988) (notes).cbr', 'K for Kestrel', 1, ComicUnit.issue, '', 1988);
      check('Otto Marlowe 04 - Otto Marlowe Gets It Together(2007) (notes).cbz', 'Otto Marlowe', 4, ComicUnit.issue,
          'Otto Marlowe Gets It Together', 2007);
      check('Paper Festival (2005) (notes).cbr', '', null, null, 'Paper Festival', 2005);
      check('Some Tale Ch. 10.5.cbz', 'Some Tale', 10.5, ComicUnit.chapter, '');
      check('Some Tale 1984.cbz', '', null, null, 'Some Tale 1984');
      check('012.cbz', '', 12, ComicUnit.issue, '');
      final both = parseComicName('Some Tale v02 c015.cbz');
      expect((both.volume, both.number, both.unit, both.prefix), (2, 15, ComicUnit.chapter, 'Some Tale'));
    });

    test('labels', () {
      ComicBook b(String f) => comicBook(id: 'x', file: f);
      expect(b('Iron Lantern v01.cbz').label, 'Volume 1');
      expect(b('57 - The Quiet Ones (1).cbz').label, '#57 · The Quiet Ones (1)');
      expect(b('Tale c10.5.cbz').label, 'Chapter 10.5');
      expect(b('The Annotated Marlowe.cbr').label, 'The Annotated Marlowe');
    });
  });

  group('series', () {
    test('two stories in one folder are two series', () {
      final out = groupComics(folder('Iron Lantern', [
        for (var i = 1; i <= 47; i++) 'Iron Lantern Embers ${three(i)}.cbz',
        for (var i = 1; i <= 13; i++) 'Iron Lantern v${two(i)} (2021) (Digital).cbz',
      ]));
      expect([for (final s in out) (s.name, s.counts)], [('Iron Lantern', '13 volumes'), ('Iron Lantern Embers', '47 issues')]);
      expect(out.first.books.first.number, 1);
    });

    test('issues named differently carry on; short runs and one-offs are extras', () {
      final s = groupComics(folder('The Nightwarden', [
        '57 - The Quiet Ones (1).cbz',
        '58 - The Quiet Ones (2).cbz',
        for (var i = 1; i <= 3; i++) 'Dusk - The High Cost Of Candles - ${three(i)}.cbr',
        for (var i = 1; i <= 56; i++) 'Nightwarden ${three(i)} (1989) (digital).cbr',
        'Nightwarden Special 01 - The Song of Ashes.cbz',
        'The Quotable Nightwarden.cbr',
      ])).single;
      expect(s.name, 'The Nightwarden');
      expect([for (final b in s.books) b.number], [for (var i = 1; i <= 58; i++) i]);
      expect(s.counts, '58 issues · 5 extras');
      expect([for (final b in s.extras) b.label], [
        'Dusk - The High Cost Of Candles #1',
        'Dusk - The High Cost Of Candles #2',
        'Dusk - The High Cost Of Candles #3',
        'Nightwarden Special #1 · The Song of Ashes',
        'The Quotable Nightwarden',
      ]);
    });

    test('the folder\'s name is used though the files spell it another way', () {
      final s = groupComics(folder('Highschool Of The Deep', [
        for (final i in [10, 2, 1]) 'High_School_Of_The_Deep_Chp-${three(i)}.cbr',
      ])).single;
      expect((s.name, s.counts), ('Highschool Of The Deep', '3 chapters'));
      expect([for (final b in s.books) b.number], [1, 2, 10]);
    });

    test('volumes come before the chapters after them; loose files group by name', () {
      final s = groupComics(folder('Tale', ['Tale c021.cbz', 'Tale v02.cbz', 'Tale v01.cbz', 'Tale c020.cbz'])).single;
      expect([for (final b in s.books) b.label], ['Volume 1', 'Volume 2', 'Chapter 20', 'Chapter 21']);
      final loose = groupComics([
        for (final f in ['Moon 2.cbz', 'Moon 1.cbz', 'Alone.cbz']) comicBook(id: f, file: f),
      ]);
      expect([for (final s in loose) (s.name, s.books.length)], [('Alone', 1), ('Moon', 2)]);
    });
  });

  group('from Jellyfin', () {
    late Directory dir;
    late Storage storage;
    late ServersModel servers;
    late ServerVideosModel jf;
    late ComicsModel comics;
    late JellyfinComics reader;
    late ServerEntry entry;
    late FakeServer server;

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('hometunes_comics');
      storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
      final secrets = MemorySecretStore();
      final lib = LibraryModel(storage, secrets: secrets);
      await lib.load();
      servers = ServersModel(storage, lib);
      server = FakeServer();
      entry = await servers.add(
          type: ServerType.jellyfin, name: 'Den', url: 'http://10.0.0.5:8096', username: 'james', password: 'sesame', uses: {MediaKind.comics});
      jf = ServerVideosModel(
          storage: storage, servers: servers, videos: VideoLibraryModel(storage, lib), secrets: secrets, httpClient: () => server.client);
      comics = ComicsModel(storage);
      reader = JellyfinComics(storage: storage, comics: comics, servers: servers, host: jf, artDir: storage.artDir);
      jf.comics = reader;
      await jf.load();
      await reader.load();
    });
    tearDown(() async {
      reader.dispose();
      jf.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a sync fills the tab, with covers; an EPUB is left out; it\'s there next time', () async {
      await jf.sync(entry);
      expect([for (final s in comics.series) (s.name, s.counts)], [('Night Harbour', '2 volumes'), ('Paper Moon by A Writer', '1 book')]);
      final cover = comics.series.first.cover!;
      expect(File(cover).existsSync(), isTrue);
      expect(comics.series.first.books.first.id, remoteComicId(entry.id, 'b1'));
      expect(reader.statusFor(entry), contains('3 comics'));
      expect(reader.okFor(entry), isTrue);
      // The sign-in is in a header, never in an address.
      expect(server.requests.where((r) => '${r.url}'.contains('tok1')), isEmpty);

      final next = ComicsModel(storage);
      final again = JellyfinComics(storage: storage, comics: next, servers: servers, host: jf, artDir: storage.artDir);
      await again.load();
      expect(next.series.first.cover, cover);
      again.dispose();
    });

    test('a server that doesn\'t list folders: the path says which one', () async {
      server.listsFolders = false;
      await jf.sync(entry);
      expect([for (final s in comics.series) s.name], ['Night Harbour', 'Paper Moon by A Writer']);
    });

    test('switched off, they leave the tab; what was finished is kept for when it\'s back', () async {
      await jf.sync(entry);
      await comics.setFinished([comics.series.first.books.first], true);
      await servers.setUse(servers.byId(entry.id)!, MediaKind.comics, false);
      expect(comics.series, isEmpty);
      await servers.setUse(servers.byId(entry.id)!, MediaKind.comics, true);
      await jf.sync(servers.byId(entry.id)!);
      expect(comics.stateOf(comics.series.first), ComicState.inProgress);
    });

    ComicBook book(String item) => [for (final s in comics.series) ...s.all].firstWhere((b) => b.id == remoteComicId(entry.id, item));
    Map<String, dynamic> there(String item) => server.userData[item] ?? const {};

    test('the first read puts both sides\' finished marks together', () async {
      server.userData['b1'] = {'Played': true, 'PlaybackPositionTicks': 0, 'LastPlayedDate': '2026-12-01T10:00:00.0000000Z'};
      await comics.setFinished([comicBook(id: remoteComicId(entry.id, 'b2'), file: 'x.cbz')], true);
      await reader.sendMarks();
      expect(server.marks, isEmpty); // not before it knows what's there
      await jf.sync(entry);
      await reader.sendMarks();
      expect((comics.isFinished(book('b1')), comics.isFinished(book('b2'))), (true, true));
      expect(there('b2')['Played'], isTrue);
      expect(comics.finishedAt(book('b1').id), DateTime.utc(2026, 12, 1, 10).millisecondsSinceEpoch);
      expect(server.marks.length, 1); // what came from there isn't sent back
    });

    test('finished and not finished, both ways', () async {
      await jf.sync(entry);
      await comics.setFinished([book('b1')], true);
      await reader.sendMarks();
      expect(there('b1')['Played'], isTrue);
      await comics.setFinished([book('b1')], false);
      await reader.sendMarks();
      expect(there('b1')['Played'], isFalse);

      server.userData['b2'] = {'Played': true, 'PlaybackPositionTicks': 0};
      await jf.sync(entry);
      expect(comics.isFinished(book('b2')), isTrue);
      server.userData['b2'] = {'Played': false, 'PlaybackPositionTicks': 0};
      await jf.sync(entry);
      expect(comics.isFinished(book('b2')), isFalse);
      final sent = server.marks.length;
      await jf.sync(entry);
      await reader.sendMarks();
      expect(server.marks.length, sent); // nothing changed, nothing sent
    });

    test('marked while the server was away: sent after the next read', () async {
      await jf.sync(entry);
      server.marksFail = true;
      await comics.setFinished([book('b1')], true);
      await reader.sendMarks();
      server.marksFail = false;
      // The app was closed in between.
      final next = ComicsModel(storage);
      await next.load();
      final again = JellyfinComics(storage: storage, comics: next, servers: servers, host: jf, artDir: storage.artDir);
      jf.comics = again;
      await again.load();
      await jf.sync(entry);
      await again.sendMarks();
      expect(next.finishedAt(remoteComicId(entry.id, 'b1')), isNotNull);
      expect(there('b1')['Played'], isTrue);
      again.dispose();
      jf.comics = reader;
    });

    test('losing the marks here doesn\'t clear them on the server', () async {
      await jf.sync(entry);
      await comics.setFinished([book('b1')], true);
      await reader.sendMarks();
      await storage.write(ComicsModel.fileName, <String, dynamic>{});
      await comics.load();
      expect(comics.isFinished(book('b1')), isFalse);
      await jf.sync(entry);
      await reader.sendMarks();
      expect((comics.isFinished(book('b1')), there('b1')['Played']), (true, true));
    });

    test('the page goes along; the later one wins; another app\'s number is left alone', () async {
      comics.now = () => DateTime.utc(2026, 12, 20).millisecondsSinceEpoch;
      await jf.sync(entry);
      await comics.savePlace(book('b1'), page: 11, pages: 95, down: 0.5);
      await reader.sendMarks();
      expect(there('b1')['PlaybackPositionTicks'], 110095);
      expect(there('b1')['LastPlayedDate'], '2026-12-20T00:00:00.000Z');

      // Read on somewhere else.
      server.userData['b1'] = {'Played': false, 'PlaybackPositionTicks': 300095, 'LastPlayedDate': '2026-12-21T00:00:00.0000000Z'};
      await jf.sync(entry);
      expect((comics.placeOf(book('b1'))!.page, comics.placeOf(book('b1'))!.pages), (30, 95));

      // Both at once: this device read later.
      comics.now = () => DateTime.utc(2026, 12, 24).millisecondsSinceEpoch;
      await comics.savePlace(book('b1'), page: 40, pages: 95);
      server.userData['b1'] = {'Played': false, 'PlaybackPositionTicks': 350095, 'LastPlayedDate': '2026-12-22T00:00:00.0000000Z'};
      await jf.sync(entry);
      await reader.sendMarks();
      expect((comics.placeOf(book('b1'))!.page, there('b1')['PlaybackPositionTicks']), (40, 400095));

      // Jellyfin's own reader.
      server.userData['b1'] = {'Played': false, 'PlaybackPositionTicks': 120000, 'LastPlayedDate': '2026-12-25T00:00:00.0000000Z'};
      final sent = server.marks.length;
      await jf.sync(entry);
      await reader.sendMarks();
      expect((comics.placeOf(book('b1'))!.page, server.marks.length), (40, sent));

      // Finished there: the place goes.
      server.userData['b1'] = {'Played': true, 'PlaybackPositionTicks': 0, 'LastPlayedDate': '2026-12-26T00:00:00.0000000Z'};
      await jf.sync(entry);
      expect((comics.isFinished(book('b1')), comics.placeOf(book('b1'))), (true, null));
    });

    test('a server that keeps no place for a book: finished marks still go, your page stays', () async {
      server.keepsPlaces = false;
      await jf.sync(entry);
      await comics.savePlace(book('b1'), page: 11, pages: 95);
      await reader.sendMarks();
      await jf.sync(entry);
      expect(comics.placeOf(book('b1'))!.page, 11);
      final sent = server.marks.length;
      await comics.savePlace(book('b1'), page: 12, pages: 95);
      await reader.sendMarks();
      expect(server.marks.length, sent);
      await comics.readToEnd(book('b1'));
      await reader.sendMarks();
      expect(there('b1')['Played'], isTrue);
    });

    test('the place as the server\'s number', () {
      ComicPlace at(int page, int pages) => (page: page, down: 0, pages: pages, atMs: 1);
      expect(comicPlaceFrom(comicTicks(at(0, 5)), atMs: 1), at(0, 5));
      expect(comicPlaceFrom(comicTicks(at(9998, 9999)), atMs: 1), at(9998, 9999));
      expect([comicPlaceFrom(0, atMs: 1), comicPlaceFrom(120000, atMs: 1), comicPlaceFrom(950095, atMs: 1)], [null, null, null]);
    });

    group('downloaded', () {
      late FakeEngine engine;
      late DownloadsModel dl;
      String id(String item) => remoteComicId(entry.id, item);

      setUp(() async {
        await jf.sync(entry);
        engine = FakeEngine();
        final lib = LibraryModel(storage);
        final videos = VideoLibraryModel(storage, lib);
        dl = DownloadsModel(
          storage: storage,
          library: lib,
          playlists: PlaylistsModel(storage),
          videos: videos,
          engine: engine,
          sources: AppDownloadSources(lib, videos, jf, comics: reader),
          comics: comics,
        );
        reader
          ..isDownloaded = dl.isDownloaded
          ..downloadedFile = dl.fileFor;
        await dl.load();
        await dl.start();
      });
      tearDown(() {
        dl.dispose();
        engine.close();
      });

      /// [item] downloads: a comic with two small pages.
      Future<void> arrive(String item) async {
        await pumpEvents();
        await engine.finish(id(item));
        final png = img.encodePng(img.Image(width: 4, height: 6));
        await zip(dl.entryOf(id(item))!.file!, {'1.png': png, '2.png': png});
      }

      test('one book: fetched with the sign-in in a header, and read from here with the server off', () async {
        final s = comics.series.first;
        expect(dl.download([DownloadItem.comic(book('b1'), s)], const DownloadQuality.original()), 1);
        await arrive('b1');
        final job = engine.jobs.single;
        expect(p.basename(job.folder), 'comics');
        expect((job.url.contains('/Items/b1/Download'), job.url.contains('tok1')), (true, false));
        expect(job.headers.values.join(), contains('tok1'));
        final e = dl.entryOf(id('b1'))!;
        expect((e.title, e.subtitle), ('Volume 1', 'Night Harbour'));
        expect(dl.foldersFor(e), isEmpty);
        expect(dl.statusOf(e), isNot(contains('Original')));
        server.down = true;
        final asked = server.requests.where((r) => r.url.path.contains('Download')).length;
        final pages = await reader.open(book('b1'));
        expect(pages.count, 2);
        await pages.close();
        expect(server.requests.where((r) => r.url.path.contains('Download')).length, asked);
      });

      test('every profile has it, and it stays when the server is removed, cover too', () async {
        dl.download([DownloadItem.comic(book('b1'), comics.series.first)], const DownloadQuality.original());
        await arrive('b1');
        await reader.rememberDownloaded();
        final other = Storage.at(Directory(p.join(dir.path, 'other'))..createSync());
        final theirs = ComicsModel(other);
        final again = JellyfinComics(
            storage: other, shared: storage, comics: theirs, servers: servers, host: jf, artDir: storage.artDir);
        await again.load();
        expect([for (final b in theirs.series.single.all) b.id], [id('b1')]);
        again.dispose();

        final cover = book('b1').cover!;
        await reader.forget(entry.id, removed: true);
        expect([for (final b in comics.series.single.all) b.id], [id('b1')]);
        expect(File(cover).existsSync(), isTrue);
        await dl.remove([id('b1')]);
        await reader.rememberDownloaded();
        expect(comics.series, isEmpty);
      });

      test('a series kept offline: all of it, and a volume added later', () async {
        final s = comics.series.first;
        await dl.setKept(KeepKind.comic, s.key, s.name, true);
        await pumpEvents();
        expect({for (final j in engine.jobs) j.taskId}, {for (final i in ['b1', 'b2']) DownloadsModel.taskIdFor(id(i))});
        server.more = true;
        await jf.sync(entry);
        await Future<void>.delayed(const Duration(milliseconds: 2300));
        expect(dl.isPending(id('b5')), isTrue);
        final back = KeepOffline.fromJson(dl.kept.single.toJson())!;
        expect((back.kind, back.key), (KeepKind.comic, s.key));
      });
    });

    test('a library left out', () async {
      await jf.sync(entry);
      await reader.setLibrariesShown(entry, ['books'], false);
      expect(comics.series, isEmpty);
      expect(reader.statusFor(entry), contains('1 library left out'));
    });
  });

  group('yours', () {
    late Directory dir;
    late Storage storage;
    setUp(() => dir = Directory.systemTemp.createTempSync('hometunes_comics_mine'));
    setUp(() => storage = Storage.at(dir));
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('finished and favourites are saved; extras don\'t hold up a finished series', () async {
      final m = ComicsModel(storage)..setServerComics('s', folder('Tale', ['Tale 1.cbz', 'Tale 2.cbz', 'Special.cbz']));
      final s = m.series.single;
      expect(m.stateOf(s), ComicState.notStarted);
      await m.setFinished(s.books, true);
      await m.setFavourite(s, true);
      expect(m.stateOf(s), ComicState.finished);
      final again = ComicsModel(storage)..setServerComics('s', folder('Tale', ['Tale 1.cbz', 'Tale 2.cbz', 'Special.cbz']));
      await again.load();
      expect((again.finishedIn(again.series.single), again.isFavourite(again.series.single)), (2, true));
    });

    test('carrying on: the place you\'re at, else the next in a series; the latest first', () async {
      var t = 100;
      final m = ComicsModel(storage)
        ..now = (() => t++)
        ..setServerComics('s', [
          ...folder('Tale', ['Tale 1.cbz', 'Tale 2.cbz', 'Tale 3.cbz']),
          ...folder('Moon', ['Moon 1.cbz', 'Moon 2.cbz']),
          ...folder('Done', ['Done 1.cbz']),
          ...folder('New', ['New 1.cbz']),
        ]);
      ComicSeries s(String n) => m.series.firstWhere((x) => x.name == n);
      await m.setFinished([s('Tale').books.first, s('Done').books.first], true);
      await m.savePlace(s('Moon').books.last, page: 4, pages: 9);
      expect([for (final c in m.carryOn) (c.series.name, c.book.number)], [('Moon', 2), ('Tale', 2)]);
      expect((m.fractionOf(s('Moon').books.last), m.fractionOf(s('Tale').books[1])), (0.5, null));
    });

    test('a merged backup has both devices\' marks, and the later place', () {
      expect(
        SystemBackup.mergeFile('comics.json', {
          'finished': {'a': 1},
          'favourites': ['x'],
          'places': {'c': {'page': 1, 'atMs': 5}, 'd': {'page': 1, 'atMs': 5}},
          'styles': {'x': 'scroll'},
        }, {
          'finished': {'b': 2},
          'favourites': ['x', 'y'],
          'places': {'c': {'page': 9, 'atMs': 4}, 'd': {'page': 9, 'atMs': 6}},
          'styles': {'x': 'leftToRight', 'y': 'rightToLeft'},
        }),
        {
          'finished': {'a': 1, 'b': 2},
          'favourites': ['x', 'y'],
          'places': {'c': {'page': 1, 'atMs': 5}, 'd': {'page': 9, 'atMs': 6}},
          'styles': {'x': 'scroll', 'y': 'rightToLeft'},
        },
      );
    });

    Future<ComicsModel> pump(WidgetTester tester, Widget home, AppNav nav, {Size size = const Size(1100, 900), bool full = true, DownloadsModel? downloads}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final m = ComicsModel(storage);
      if (full) {
        m.setServerComics('s', [
          ...folder('Night Harbour', ['Night Harbour v01.cbz', 'Night Harbour v02.cbz', 'Artbook.cbz']),
          ...folder('Paper Moon', ['Paper Moon 001.cbz']),
        ]);
      }
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(LibraryModel(storage)),
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider<ComicsModel>.value(value: m),
          ChangeNotifierProvider<DownloadsModel?>.value(value: downloads),
        ],
        child: MaterialApp(theme: buildTheme(), home: Navigator(key: nav.keys[AppNav.comicsTab], onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => home))),
      ));
      await tester.pumpAndSettle();
      return m;
    }

    testWidgets('the tab, its sub-tabs and a series\' page', (tester) async {
      final nav = AppNav()..tab = AppNav.comicsTab;
      final m = await pump(tester, const ComicsScreen(), nav);
      expect(find.byKey(ValueKey('comic-series:s|Night Harbour')), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'moon');
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('comic-series:s|Night Harbour')), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('comic-series:s|Night Harbour')));
      await tester.pumpAndSettle();
      expect(find.byType(ComicSeriesScreen), findsOneWidget);
      expect(find.text('Extras'), findsOneWidget);
      // Right-click the second volume: everything up to it.
      await tester.tap(find.byKey(const ValueKey('comic-book:jfc:s:Night Harbour/Night Harbour v02.cbz')), buttons: 2);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('comic-menu-finished-to-here')));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(m.stateOf(m.byKey('s|Night Harbour')!), ComicState.finished);
      nav.current!.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Finished'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('comic-series:s|Night Harbour')), findsOneWidget);
      expect(find.byKey(ValueKey('comic-series:s|Paper Moon')), findsNothing);
    });

    testWidgets('downloading from the menus; the mark, the Downloaded tab and the Downloads page', (tester) async {
      final engine = FakeEngine();
      final lib = LibraryModel(storage);
      final nav = AppNav()..tab = AppNav.comicsTab;
      late DownloadsModel dl;
      await tester.runAsync(() async {
        dl = DownloadsModel(
          storage: storage,
          library: lib,
          playlists: PlaylistsModel(storage),
          videos: VideoLibraryModel(storage, lib),
          engine: engine,
          sources: FakeSources(),
        );
        await dl.load();
        await dl.start();
      });
      await pump(tester, const ComicsScreen(), nav, downloads: dl);
      expect(find.byKey(const ValueKey('downloaded-mark')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('comic-series:s|Night Harbour')), buttons: 2);
      await tester.pumpAndSettle();
      expect(find.text('Keep offline'), findsOneWidget);
      // Files are made on the way, so real time and the test's take turns.
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.tap(find.text('Download all 3'));
      await settle();
      expect(engine.jobs, hasLength(3));
      await tester.runAsync(() => engine.finish('jfc:s:Night Harbour/Night Harbour v01.cbz'));
      await settle();
      expect(find.descendant(of: find.byKey(const ValueKey('downloaded-mark')), matching: find.text('1')), findsOneWidget);
      expect(find.byKey(const ValueKey('download-progress')), findsOneWidget);
      await tester.ensureVisible(find.text('Downloaded'));
      await tester.tap(find.text('Downloaded'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('comic-series:s|Night Harbour')), findsOneWidget);
      expect(find.byKey(const ValueKey('comic-series:s|Paper Moon')), findsNothing);
      nav.openComicSeries('s|Night Harbour');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('download-menu')), findsOneWidget);

      await pump(tester, const DownloadsScreen(), AppNav(), downloads: dl, size: const Size(360, 740));
      expect(find.text('Volume 1'), findsOneWidget);
      expect(find.byTooltip('Make it mine'), findsNothing);
      await tester.ensureVisible(find.text('Music & books'));
      await tester.tap(find.text('Music & books'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Volume 1'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      dl.dispose();
      engine.close();
    });

    testWidgets('Search: series by name, one volume by its number', (tester) async {
      await pump(tester, const SearchScreen(), AppNav());
      await tester.enterText(find.byType(TextField), 'harbour');
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('search-comics')), matching: find.byType(ComicSeriesCard)), findsOneWidget);
      expect(find.byKey(const ValueKey('search-comic-books')), findsNothing);
      await tester.enterText(find.byType(TextField), 'harbour volume 2');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-comics')), findsNothing);
      final one = tester.widget<ComicBookCard>(find.byType(ComicBookCard));
      expect((one.series.name, one.book.number), ('Night Harbour', 2));
      expect(find.text('Volume 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Home\'s Jump back in: a card at your page, one for the next volume', (tester) async {
      final nav = AppNav();
      final m = ComicsModel(storage)..setServerComics('s', folder('Night Harbour', ['Night Harbour v01.cbz', 'Night Harbour v02.cbz']));
      final books = m.series.single.books;
      await tester.runAsync(() => m.savePlace(books.first, page: 4, pages: 9));
      Future<void> card() async {
        final jump = jumpsFrom(lib: LibraryModel(storage), comics: m).single;
        await tester.pumpWidget(ChangeNotifierProvider.value(
          value: nav,
          child: MaterialApp(theme: buildTheme(), home: Scaffold(body: Center(child: JumpCard(jump: jump)))),
        ));
      }

      await card();
      expect(find.text('Continue reading'), findsOneWidget);
      expect(find.text('Volume 1 · Page 5 of 9'), findsOneWidget);
      expect(find.byTooltip('Carry on reading'), findsOneWidget);
      await tester.runAsync(() => m.readToEnd(books.first));
      await card();
      expect(find.text('Next: Volume 2'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Night Harbour').last);
      expect(nav.tab, AppNav.comicsTab);
    });

    testWidgets('a phone fits every page and size', (tester) async {
      final nav = AppNav()..tab = AppNav.comicsTab;
      await pump(tester, const ComicsScreen(), nav, size: const Size(360, 740));
      nav.openComicSeries('s|Night Harbour');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(ComicSeriesScreen), findsOneWidget);
    });

    testWidgets('nothing yet: the button goes to its place in Settings', (tester) async {
      final nav = AppNav()..tab = AppNav.comicsTab;
      await pump(tester, const ComicsScreen(), nav, full: false);
      await tester.tap(find.byKey(const ValueKey('comics-open-settings')));
      expect(nav.tab, AppNav.settingsTab);
      final r = nav.takeSettingsRequest()!;
      expect((r.page, r.setting), ('server', 'comics-server'));
    });

    testWidgets('the phone\'s bar: six buttons, each its own tab; none lit while Settings shows', (tester) async {
      final nav = AppNav();
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: nav,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(bottomNavigationBar: PhoneTabBar())),
      ));
      for (final (label, tab) in [
        ('Search', 1),
        ('Library', AppNav.libraryTab),
        ('Books', AppNav.booksTab),
        ('Digital', AppNav.comicsTab),
        ('Videos', AppNav.videosTab),
        ('Home', 0),
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(nav.tab, tab);
        expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).indicatorColor, isNull);
      }
      expect(find.text('Settings'), findsNothing);
      nav.openSettings('server');
      await tester.pumpAndSettle();
      expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).indicatorColor, Colors.transparent);
      // Home still works from there.
      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();
      expect(nav.tab, 0);
    });
  });
}

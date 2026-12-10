// Films stand alone (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 1). Two
// different films with the same name ("Dune" from 1984 and 2021) are two listings, told apart by
// year, then folder; a film's parts, copies and extras still stay together; shows never split.
// What was kept for the name (favourite, speed, a place in a film collection, sidebar links)
// follows to each film, and back when one film has the name to itself again.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/quick_link.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/film_split.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_groups.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:path/path.dart' as p;

VideoItem _film(String path, {String name = 'Dune', int? year, String category = 'Films', bool extra = false, String? id}) =>
    VideoItem(
      id: id ?? 'video:$path',
      path: path,
      title: name,
      collection: name,
      category: category,
      year: year,
      extra: extra,
    );

void main() {
  group('splitFilms', () {
    test('two films with one name and different years are two films, oldest first', () {
      final old = _film('/v/Films/Dune (1984)/Dune (1984).mkv', year: 1984);
      final dune = _film('/v/Films/Dune (2021)/Dune (2021).mkv', year: 2021);
      final split = splitFilms('dune', [dune, old])!;
      expect(split.length, 2);
      expect([for (final l in split.values) l.single.year], [1984, 2021]);
      expect(split.keys.every((k) => isFilmKeyOf(k, 'dune')), isTrue);
      expect(split.keys.first, filmKey('dune', '/v/Films/Dune (1984)'));
      // The same every time, and whatever the case of the folder.
      expect(splitFilms('dune', [old, dune])!.keys, split.keys);
      expect(filmKey('dune', '/V/FILMS/Dune (1984)'), filmKey('dune', '/v/Films/Dune (1984)'));
    });

    test('one film stays one collection: its parts, its copies, the same year twice', () {
      expect(splitFilms('dune', [_film('/v/Films/Dune (2021)/Dune.mkv', year: 2021)]), isNull);
      final parts = [
        _film('/v/Films/Dune (2021)/Dune CD1.mkv', year: 2021),
        _film('/v/Films/Dune (2021)/Dune CD2.mkv', year: 2021),
      ];
      expect(splitFilms('dune', parts), isNull);
      // The same film in two places, same year (a local copy and another folder): together.
      expect(
          splitFilms('dune', [_film('/a/Films/Dune (2021)/Dune.mkv', year: 2021), _film('/b/Films/Dune/Dune.mkv', year: 2021)]),
          isNull);
      // No years, one folder: can't be told apart, so together.
      expect(splitFilms('dune', [_film('/v/Films/Dune/Dune.mkv'), _film('/v/Films/Dune/Dune.avi')]), isNull);
    });

    test('shows and videos that aren\'t films never split', () {
      VideoItem ep(int e, int year) => VideoItem(
          id: 'video:/v/TV/Dune/S01E0$e.mkv', path: '/v/TV/Dune/S01E0$e.mkv', title: 'E$e', collection: 'Dune', category: 'TV', season: 1, episode: e, year: year);
      expect(splitFilms('dune', [ep(1, 2000), ep(2, 2001)]), isNull);
      expect(
          splitFilms('holiday', [
            _film('/v/Home videos/Holiday/a.mp4', name: 'Holiday', year: 2023, category: 'Home videos'),
            _film('/v/Home videos/Holiday/b.mp4', name: 'Holiday', year: 2024, category: 'Home videos'),
          ]),
          isNull);
    });

    test('no years: told apart by folder; a film with no year joins one in its folder', () {
      final split = splitFilms('dune', [_film('/v/Films/Dune A/Dune.mkv'), _film('/v/Films/Dune B/Dune.mkv')])!;
      expect(split.length, 2);
      final joined = splitFilms('dune', [
        _film('/v/Films/Dune (1984)/Dune.mkv', year: 1984),
        _film('/v/Films/Dune (1984)/Dune part 2.mkv'),
        _film('/v/Films/Dune (2021)/Dune.mkv', year: 2021),
      ])!;
      expect([for (final l in joined.values) l.length], [2, 1]);
    });

    test('two films loose in one Films folder get different keys', () {
      final split = splitFilms('dune', [_film('/v/Films/Dune 1984.mkv', year: 1984), _film('/v/Films/Dune 2021.mkv', year: 2021)])!;
      expect(split.length, 2);
      expect(split.keys.toSet().length, 2);
    });

    test('extras go with the film whose folder holds them', () {
      final split = splitFilms('dune', [
        _film('/v/Films/Dune (1984)/Dune.mkv', year: 1984),
        _film('/v/Films/Dune (2021)/Dune.mkv', year: 2021),
        _film('/v/Films/Dune (2021)/Extras/Trailer.mkv', extra: true),
      ])!;
      final newer = split.values.last;
      expect(newer.length, 2);
      expect(newer.last.extra, isTrue);
      expect(split.values.first.length, 1);
    });

    test('Jellyfin films with one name and no year are told apart by their ids', () {
      final split = splitFilms('halloween', [
        _film('jellyfin://den/a.mkv', name: 'Halloween', id: 'jf:den:a'),
        _film('jellyfin://den/b.mkv', name: 'Halloween', id: 'jf:den:b'),
      ])!;
      expect(split.length, 2);
    });
  });

  group('in the library', () {
    late Directory dir;
    late Storage storage;
    late LibraryModel lib;
    late VideoLibraryModel videos;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('hometunes_film_split');
      storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
    });
    tearDown(() async {
      await videos.settle();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    File file(String rel) => File(p.joinAll([dir.path, 'vids', ...rel.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1]);

    List<VideoCollection> dunes() => [for (final c in videos.collections) if (c.name == 'Dune') c];

    test('two Dunes are two films, each with its own page key and extras', () async {
      file('Films/Dune (1984)/Dune (1984).mkv');
      file('Films/Dune (2021)/Dune (2021).mkv');
      file('Films/Dune (2021)/Extras/Trailer.mkv');
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
      final both = dunes();
      expect(both.length, 2);
      expect(both.every(isFilm), isTrue);
      expect(both.map((c) => c.year).toSet(), {1984, 2021});
      expect(both.map((c) => c.key).toSet().length, 2);
      // Offered as a film collection of their own.
      final offer = videos.localSuggestions.where((x) => x.name == 'Dune').single;
      expect(offer.films.toSet(), both.toSet());
      final newer = both.firstWhere((c) => c.year == 2021);
      expect(newer.videos.length, 2); // with its trailer
      // Found by its key (pages, links), and each video knows which one it's in.
      expect(videos.collectionNamed(newer.key), same(newer));
      expect(videos.collectionNamed(newer.linkId), same(newer));
      for (final c in both) {
        for (final v in c.videos) {
          expect(videos.keyOf(v), c.key);
          expect(videos.collectionOf(v), same(c));
        }
      }
    });

    test('what was kept for the name goes to each film, and back when one is left', () async {
      file('Films/Dune (2021)/Dune (2021).mkv');
      await lib.addVideoFolder(p.join(dir.path, 'vids'));
      await videos.scan();
      final only = videos.collectionNamed('Dune')!;
      expect(only.key, 'dune');
      await videos.setFavourite(only, true);
      videos.rememberSpeed(only.key, 1.5);
      final g = videos.groups.create('Sci-fi', [only]);
      await lib.addQuickLink(QuickLink(QuickLinkKind.collection, only.linkId, only.name));
      final moves = <(String, List<String>)>[];
      videos.onCollectionKeysMoved = (from, to) {
        moves.add((from, to));
        lib.settings.layout.moveCollectionLinks(from, to);
      };

      // The 1984 film turns up: two films, both carrying what "Dune" had.
      final old = file('Films/Dune (1984)/Dune (1984).mkv');
      await videos.scan();
      final both = dunes();
      expect(both.length, 2);
      for (final c in both) {
        expect(videos.isFavourite(c), isTrue);
        expect(videos.speedFor(c.key), 1.5);
        expect(videos.groups.of(c.key).single.id, g.id);
      }
      expect(g.keys.length, 2);
      expect(moves.first.$1, 'dune');
      expect(moves.first.$2.toSet(), both.map((c) => c.key).toSet());
      final links = lib.settings.layout.quickLinks.where((l) => l.kind == QuickLinkKind.collection).toList();
      expect(links.map((l) => l.id).toSet(), both.map((c) => c.key).toSet());

      // Each one's own from now on.
      final newer = both.firstWhere((c) => c.year == 2021);
      final older = both.firstWhere((c) => c.year == 1984);
      await videos.setFavourite(older, false);
      expect(videos.isFavourite(newer), isTrue);
      // Edit collection saved with the same name keeps it on its own key.
      await videos.editCollection(newer, name: 'Dune', description: 'The new one');
      final edited = videos.collectionNamed(newer.key)!;
      expect(edited.description, 'The new one');
      expect(videos.isFavourite(edited), isTrue);
      expect(videos.collectionNamed(older.key)!.description, isNot('The new one'));

      // Kept through a restart.
      await videos.settle();
      final again = VideoLibraryModel(storage, lib);
      await again.load();
      expect([for (final c in again.collections) if (c.name == 'Dune' && again.isFavourite(c)) c.year], [2021]);
      await again.settle();

      // The 1984 film goes: the 2021 one has the name to itself, with what it had.
      old.deleteSync();
      await videos.scan();
      final alone = videos.collectionNamed('Dune')!;
      expect(alone.key, 'dune');
      expect(alone.year, 2021);
      expect(videos.isFavourite(alone), isTrue);
      expect(videos.groups.of('dune').single.id, g.id);
      // A link to its old key still opens it.
      expect(videos.collectionNamed(newer.key), same(alone));
    });

    test('Jellyfin films with the same name are two films', () async {
      VideoItem server(String id, int year) => VideoItem(
          id: 'jf:den:$id', path: 'jellyfin://den/$id.mkv', title: 'Halloween', collection: 'Halloween', category: 'Films', year: year);
      videos.setServerVideos('den', [server('a', 1978), server('b', 2018)]);
      final films = [for (final c in videos.collections) if (c.name == 'Halloween') c];
      expect(films.length, 2);
      expect(films.every(isFilm), isTrue);
    });
  });
}

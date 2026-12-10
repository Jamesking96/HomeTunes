// Films stand alone (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 1).
//
// Videos are grouped into collections by name, like songs into albums. That's right for a show's
// episodes, but two different films with the same name ("Dune" from 1984 and from 2021, both
// cleaned to "Dune") were joined into one collection with two videos, which then looked like a
// show. The user (10 Dec): films with the same names "should be separate listings", told apart by
// name and year, then folder.
//
// [splitFilms] looks at one name's videos and, only when they're two or more different films,
// says which videos go together. Everything else (a show, one film, one film's two parts, two
// copies of the same film) is left as one collection, so its key, and everything saved under it,
// stays as it was.
//
// A split film's key is the name's key plus `#` and a short stamp of its folder (a Jellyfin film:
// its id), so it doesn't move when the user changes its year. No Flutter, so it's unit tested
// directly (test/film_split_test.dart).
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import 'remote_videos.dart' show isRemoteVideoId;

/// Category names whose videos are films (as `services/video_names.dart` and Jellyfin's movie
/// libraries name them).
const filmCategoryNames = {'films', 'movies', 'film', 'movie'};

/// Whether [category] is a films category ("Films", "Movies").
bool isFilmCategory(String? category) => category != null && filmCategoryNames.contains(category.trim().toLowerCase());

/// Where a film is: its folder, or for a server film its id (every Jellyfin film is its own item,
/// and they all share one made-up folder).
String filmFolderOf(VideoItem v) => isRemoteVideoId(v.id) ? v.id : p.dirname(v.path);

/// The key a film split off from [baseKey] is kept under: `<name key>#<stamp of its folder>`.
String filmKey(String baseKey, String folder) => '$baseKey#${_stamp(folder)}';

/// Whether [key] is a split film's key made from [baseKey] (that name's key).
bool isFilmKeyOf(String key, String baseKey) => key.length > baseKey.length + 1 && key.startsWith('$baseKey#');

/// A short, steady stamp of [text] (FNV-1a, 32 bits, as 8 hex digits). The same text gives the
/// same stamp on every device and every run, so keys are the same everywhere.
String _stamp(String text) {
  var h = 0x811c9dc5;
  for (final c in text.toLowerCase().replaceAll('\\', '/').codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// [videos] all have the collection key [baseKey]. Returns null when they're one collection (a
/// show, one film, one film's parts or copies), else each film's key and its videos (extras
/// included), oldest film first.
///
/// Only films are split: every video that isn't an extra has a films category and no season or
/// episode. Films are told apart by year; a film with no year goes with a film in the same folder,
/// else stands alone by its folder.
Map<String, List<VideoItem>>? splitFilms(String baseKey, List<VideoItem> videos) {
  final main = [for (final v in videos) if (!v.extra) v];
  if (main.length < 2) return null;
  if (main.any((v) => v.season != null || v.episode != null || !isFilmCategory(v.category))) return null;

  // Each film's main videos, by year where known.
  final films = <String, List<VideoItem>>{};
  for (final v in main) {
    if (v.year != null) (films['y${v.year}'] ??= []).add(v);
  }
  for (final v in main) {
    if (v.year != null) continue;
    final folder = filmFolderOf(v);
    final withYear = films.entries
        .where((e) => e.key.startsWith('y') && e.value.any((o) => filmFolderOf(o) == folder))
        .map((e) => e.key)
        .firstOrNull;
    (films[withYear ?? 'f$folder'] ??= []).add(v);
  }
  if (films.length < 2) return null;

  // In a steady order: by year (films with none last), then folder.
  String firstFolder(List<VideoItem> l) => ([for (final v in l) filmFolderOf(v)]..sort()).first;
  int? yearOf(List<VideoItem> l) => l.map((v) => v.year).whereType<int>().firstOrNull;
  final order = films.values.toList()
    ..sort((a, b) {
      final ya = yearOf(a), yb = yearOf(b);
      if (ya != yb) return ya == null ? 1 : (yb == null ? -1 : ya.compareTo(yb));
      return firstFolder(a).compareTo(firstFolder(b));
    });

  // Keys: the folder's stamp; two films in one folder (loose in "Films") add their year, or a
  // number.
  final out = <String, List<VideoItem>>{};
  for (final l in order) {
    var key = filmKey(baseKey, firstFolder(l));
    if (out.containsKey(key)) {
      final year = yearOf(l);
      key = year != null && !out.containsKey('$key-$year') ? '$key-$year' : key;
      for (var n = 2; out.containsKey(key); n++) {
        key = '${filmKey(baseKey, firstFolder(l))}-$n';
      }
    }
    out[key] = [...l];
  }

  // Extras go with the film whose folder holds them (the deepest), else the first film.
  for (final x in videos.where((v) => v.extra)) {
    String? best;
    var depth = -1;
    for (final e in out.entries) {
      for (final v in e.value) {
        if (v.extra) continue;
        final folder = filmFolderOf(v);
        if (isRemoteVideoId(v.id)) continue;
        if ((folder == p.dirname(x.path) || p.isWithin(folder, x.path)) && folder.length > depth) {
          best = e.key;
          depth = folder.length;
        }
      }
    }
    out[best ?? out.keys.first]!.add(x);
  }
  return out;
}

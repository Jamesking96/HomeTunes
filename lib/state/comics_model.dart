// The Digital Books tab's live data (step 1, 24 Dec 2026): every comic the servers gave, grouped into
// series (comic_names.dart), and what's this person's own about them: how far into each one they are,
// which are finished, which way each series reads (step 2) and which series are favourites
// (comics.json, in their profile's folder and in backups).
//
// server_comics.dart brings the books in ([setServerComics]). A book that goes from the server
// keeps its finished mark, for when it comes back.
import 'package:flutter/foundation.dart';

import '../models/comic.dart';
import '../services/storage.dart';
import 'comic_names.dart';

/// Which way a series reads (step 2). The names are saved.
enum ComicStyle {
  leftToRight('Left to right'),
  rightToLeft('Right to left'),
  scroll('Scroll down');

  const ComicStyle(this.label);
  final String label;
}

/// Where you are in a book: the page (0 is the first), how far down it (0 to 1, for strips), how many
/// pages it has, and when that was.
typedef ComicPlace = ({int page, double down, int pages, int atMs});

/// How far through a series you are.
enum ComicState { notStarted, inProgress, finished }

class ComicsModel extends ChangeNotifier {
  ComicsModel(this.storage);

  /// This person's data folder.
  Storage storage;
  static const fileName = 'comics.json';

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  final Map<String, List<ComicBook>> _byServer = {};
  List<ComicSeries> _series = const [];
  Map<String, ComicSeries> _byKey = const {};

  /// Book id → when it was finished (ms since 1970).
  Map<String, int> _finished = {};
  Set<String> _favourites = {};
  Map<String, ComicPlace> _places = {};
  Map<String, ComicStyle> _styles = {};

  /// Every series, A to Z.
  List<ComicSeries> get series => _series;
  ComicSeries? byKey(String key) => _byKey[key];

  // ---- loading and saving ----

  Future<void> load() async {
    final j = await storage.read(fileName);
    final finished = j is Map ? j['finished'] : null, favourites = j is Map ? j['favourites'] : null;
    _finished = {
      if (finished is Map)
        for (final e in finished.entries)
          if (e.key is String && e.value is int) e.key as String: e.value as int,
    };
    _favourites = {for (final k in favourites is List ? favourites : const []) if (k is String) k};
    final places = j is Map ? j['places'] : null, styles = j is Map ? j['styles'] : null;
    _places = {
      if (places is Map)
        for (final e in places.entries)
          if (e.key is String) e.key as String: ?_placeFrom(e.value),
    };
    _styles = {
      if (styles is Map)
        for (final e in styles.entries)
          if (e.key is String) e.key as String: ?ComicStyle.values.asNameMap()[e.value],
    };
    notifyListeners();
  }

  static ComicPlace? _placeFrom(Object? j) {
    if (j is! Map) return null;
    final page = j['page'], pages = j['pages'], down = j['down'], at = j['atMs'];
    if (page is! int || pages is! int || page < 0 || page >= pages) return null;
    return (page: page, down: down is num ? down.toDouble().clamp(0.0, 1.0) : 0, pages: pages, atMs: at is int ? at : 0);
  }

  /// Another person (profiles), or the same one after a restore.
  Future<void> useStorage(Storage s) async {
    storage = s;
    await load();
  }

  Future<void> _changed() async {
    notifyListeners();
    await _save();
  }

  Future<void> _save() => storage.write(fileName, {
        'finished': _finished,
        'favourites': _favourites.toList()..sort(),
        if (_places.isNotEmpty)
          'places': {
            for (final MapEntry(:key, value: p) in _places.entries)
              key: {'page': p.page, if (p.down > 0) 'down': p.down, 'pages': p.pages, 'atMs': p.atMs},
          },
        if (_styles.isNotEmpty) 'styles': {for (final e in _styles.entries) e.key: e.value.name},
      });

  // ---- what the servers gave ----

  void setServerComics(String serverId, List<ComicBook> books) {
    _byServer[serverId] = books;
    _group();
  }

  void removeServerComics(String serverId) {
    if (_byServer.remove(serverId) != null) _group();
  }

  void _group() {
    _series = groupComics([for (final l in _byServer.values) ...l]);
    _byKey = {for (final s in _series) s.key: s};
    notifyListeners();
  }

  // ---- finished ----

  bool isFinished(ComicBook b) => _finished.containsKey(b.id);

  Future<void> setFinished(Iterable<ComicBook> books, bool finished) async {
    final at = now();
    for (final b in books) {
      finished ? _finished.putIfAbsent(b.id, () => at) : _finished.remove(b.id);
      // Either way it starts from the beginning next time.
      _places.remove(b.id);
    }
    await _changed();
  }

  int finishedIn(ComicSeries s) => s.all.where(isFinished).length;

  /// Extras don't have to be read for a series to be finished.
  ComicState stateOf(ComicSeries s) {
    if (s.books.every(isFinished)) return ComicState.finished;
    return s.all.any((b) => isFinished(b) || _places.containsKey(b.id)) ? ComicState.inProgress : ComicState.notStarted;
  }

  /// When something in [s] was last read or finished (0: never).
  int lastRead(ComicSeries s) =>
      s.all.fold(0, (m, b) => [m, _finished[b.id] ?? 0, _places[b.id]?.atMs ?? 0].reduce((x, y) => x > y ? x : y));

  // ---- places (step 2) ----

  ComicPlace? placeOf(ComicBook b) => _places[b.id];

  /// Saves where you are in [b]. Quiet: the pages under the reader aren't redrawn at every turn of a
  /// page; [announce] does that when the reader closes.
  Future<void> savePlace(ComicBook b, {required int page, required int pages, double down = 0}) {
    final old = _places[b.id];
    if (old != null && old.page == page && old.pages == pages && (old.down - down).abs() < 0.001) return Future.value();
    _places[b.id] = (page: page, down: down, pages: pages, atMs: now());
    return _save();
  }

  /// [b] was read to its last page.
  Future<void> readToEnd(ComicBook b) {
    _finished[b.id] = now();
    _places.remove(b.id);
    return _save();
  }

  void announce() => notifyListeners();

  /// What to read next in [s]: the book you're part-way through (the latest), else the first one not
  /// finished, else the first.
  ComicBook nextIn(ComicSeries s) {
    final open = [for (final b in s.all) if (_places.containsKey(b.id)) b]
      ..sort((a, b) => _places[b.id]!.atMs.compareTo(_places[a.id]!.atMs));
    return open.firstOrNull ?? s.books.where((b) => !isFinished(b)).firstOrNull ?? s.books.first;
  }

  /// The way [s] was set to read; null until it's been chosen.
  ComicStyle? styleOf(ComicSeries s) => _styles[s.key];

  Future<void> setStyle(ComicSeries s, ComicStyle style) {
    _styles[s.key] = style;
    return _save();
  }

  // ---- favourites ----

  bool isFavourite(ComicSeries s) => _favourites.contains(s.key);

  Future<void> setFavourite(ComicSeries s, bool on) async {
    on ? _favourites.add(s.key) : _favourites.remove(s.key);
    await _changed();
  }
}

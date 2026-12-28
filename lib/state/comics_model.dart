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

/// What the servers are told about a book: finished or not, and the place in it.
typedef ComicMark = ({bool finished, ComicPlace? place});

/// What a server had for a book when it was last heard from; [ticks] is its number for the place.
typedef ComicHad = ({bool finished, int ticks});

/// How far through a series you are.
enum ComicState { notStarted, inProgress, finished }

class ComicsModel extends ChangeNotifier {
  ComicsModel(this.storage);

  /// This person's data folder.
  Storage storage;
  static const fileName = 'comics.json';

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  /// Told when this person finishes, unfinishes or reads on in these books (by id), for the server
  /// (step 3; server_comics.dart). [soon]: not just another page turned.
  void Function(Iterable<String> ids, {required bool soon})? onMarked;

  final Map<String, List<ComicBook>> _byServer = {};
  List<ComicSeries> _series = const [];
  Map<String, ComicSeries> _byKey = const {};

  /// Book id → when it was finished (ms since 1970).
  Map<String, int> _finished = {};
  Set<String> _favourites = {};
  Map<String, ComicPlace> _places = {};
  Map<String, ComicStyle> _styles = {};

  /// What each server last had ("server/user" → its item → mark), so a change made there can be told
  /// from one made here (server_comics.dart, step 3). Kept in the same file as the marks: if the file
  /// is lost or an older backup comes back, that isn't taken for marks being cleared here.
  Map<String, Map<String, ComicHad>> serverHad = {};

  /// Every series, A to Z.
  List<ComicSeries> get series => _series;
  ComicSeries? byKey(String key) => _byKey[key];

  /// Book [id] and the series it's in, or null when it isn't in the tab.
  ({ComicSeries series, ComicBook book})? find(String id) {
    for (final s in _series) {
      for (final b in s.all) {
        if (b.id == id) return (series: s, book: b);
      }
    }
    return null;
  }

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
    final had = j is Map ? j['serverHad'] : null;
    serverHad = {
      if (had is Map)
        for (final e in had.entries)
          if (e.key is String && e.value is Map)
            e.key as String: {
              for (final b in (e.value as Map).entries)
                if (b.key is String)
                  if (b.value case [final int done, final int ticks]) b.key as String: (finished: done == 1, ticks: ticks),
            },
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
        if (serverHad.isNotEmpty)
          'serverHad': {
            for (final e in serverHad.entries)
              e.key: {for (final b in e.value.entries) b.key: [b.value.finished ? 1 : 0, b.value.ticks]},
          },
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

  Future<void> setFinished(Iterable<ComicBook> list, bool finished) async {
    final at = now(), books = list.toList();
    for (final b in books) {
      finished ? _finished.putIfAbsent(b.id, () => at) : _finished.remove(b.id);
      // Either way it starts from the beginning next time.
      _places.remove(b.id);
    }
    onMarked?.call([for (final b in books) b.id], soon: true);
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
    onMarked?.call([b.id], soon: false);
    return _save();
  }

  /// [b] was read to its last page.
  Future<void> readToEnd(ComicBook b) {
    _finished[b.id] = now();
    _places.remove(b.id);
    onMarked?.call([b.id], soon: true);
    return _save();
  }

  /// The reader closed: the pages under it show the new place, and the server hears of it now.
  void announce() {
    onMarked?.call(const [], soon: true);
    notifyListeners();
  }

  // ---- the servers' marks (step 3) ----

  ComicMark markOf(String id) => (finished: _finished.containsKey(id), place: _places[id]);

  /// When [id] was finished, or null.
  int? finishedAt(String id) => _finished[id];

  /// What another device did, as the server has it (book id → its mark now, and when). It isn't sent
  /// back. A place on the same page keeps how far down it you were. Saves [serverHad] too.
  Future<void> takeMarks(Map<String, ({bool finished, ComicPlace? place, int atMs})> marks) async {
    if (marks.isEmpty) return _save();
    for (final MapEntry(key: id, value: m) in marks.entries) {
      m.finished ? _finished.putIfAbsent(id, () => m.atMs) : _finished.remove(id);
      final p = m.place, old = _places[id];
      if (p == null) {
        _places.remove(id);
      } else if (old == null || old.page != p.page || old.pages != p.pages) {
        _places[id] = p;
      }
    }
    await _changed();
  }

  // ---- carrying on (step 3: Home) ----

  /// The series you're in the middle of, the latest first: the book to read next in each and when you
  /// last read it.
  List<({ComicSeries series, ComicBook book, int atMs})> get carryOn => [
        for (final s in _series)
          if (stateOf(s) == ComicState.inProgress || s.all.any((b) => _places.containsKey(b.id)))
            (series: s, book: nextIn(s), atMs: lastRead(s)),
      ]..sort((a, b) => b.atMs.compareTo(a.atMs));

  /// How far through [b] you are, 0 to 1; null when it isn't started.
  double? fractionOf(ComicBook b) {
    final p = _places[b.id];
    return p == null ? null : (p.page + p.down + 1) / (p.pages + 1);
  }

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

// The Manga tab's live data (step 1, 24 Dec 2026): every comic the servers gave, grouped into
// series (comic_names.dart), and what's this person's own about them: which are finished and which
// series are favourites (comics.json, in their profile's folder and in backups).
//
// server_comics.dart brings the books in ([setServerComics]). A book that goes from the server
// keeps its finished mark, for when it comes back.
import 'package:flutter/foundation.dart';

import '../models/comic.dart';
import '../services/storage.dart';
import 'comic_names.dart';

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
    notifyListeners();
  }

  /// Another person (profiles), or the same one after a restore.
  Future<void> useStorage(Storage s) async {
    storage = s;
    await load();
  }

  Future<void> _changed() async {
    notifyListeners();
    await storage.write(fileName, {
      'finished': _finished,
      'favourites': _favourites.toList()..sort(),
    });
  }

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
    }
    await _changed();
  }

  int finishedIn(ComicSeries s) => s.all.where(isFinished).length;

  /// Extras don't have to be read for a series to be finished.
  ComicState stateOf(ComicSeries s) {
    if (s.books.every(isFinished)) return ComicState.finished;
    return s.all.any(isFinished) ? ComicState.inProgress : ComicState.notStarted;
  }

  /// When something in [s] was last finished (0: never).
  int lastRead(ComicSeries s) => s.all.fold(0, (m, b) => (_finished[b.id] ?? 0) > m ? _finished[b.id]! : m);

  // ---- favourites ----

  bool isFavourite(ComicSeries s) => _favourites.contains(s.key);

  Future<void> setFavourite(ComicSeries s, bool on) async {
    on ? _favourites.add(s.key) : _favourites.remove(s.key);
    await _changed();
  }
}

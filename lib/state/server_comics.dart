// Manga and comics from Jellyfin servers (the Digital Books tab, step 1, 24 Dec 2026; plan:
// claude/26_MANGA_AND_COMICS_PLAN.md). The user keeps them in Jellyfin's Books library.
//
// A Jellyfin server switched on for Digital Books in Settings › Servers is read by
// ServerVideosModel's sync (one sign-in, one schedule, as for its music: server_music.dart). Every
// cbz / cbr file in its Books libraries becomes a ComicBook `jfc:<server>:<item>`; which series
// it's in and its number come from its folder and file name (comic_names.dart). Covers are
// downloaded into `<data>/art/server-comic/<server>/`. What was read is kept in
// server_comics.json (this person's), so the tab is full at once next time.
//
// EPUB, PDF and Kindle books in the same library are left out: HomeTunes can't open them.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/comic.dart';
import '../services/comic_file.dart';
import '../services/jellyfin_client.dart';
import '../services/playback_log.dart';
import '../services/storage.dart';
import 'comic_names.dart';
import 'comics_model.dart';
import 'server_music.dart' show JellyfinHost;
import 'server_reader.dart';
import 'servers_model.dart';

const _idStart = 'jfc:';

/// The id of item [item] on server [server].
String remoteComicId(String server, String item) => '$_idStart$server:$item';

/// The server and item of a comic's id; null when it isn't one.
({String server, String item})? remoteComicParts(String id) {
  if (!id.startsWith(_idStart)) return null;
  final i = id.lastIndexOf(':');
  return i <= _idStart.length ? null : (server: id.substring(_idStart.length, i), item: id.substring(i + 1));
}

// ---- the place in a book, as the server keeps it (step 3) ----
// Jellyfin has one number for how far into anything you are, counted in ten-millionths of a second.
// A book has no time, so HomeTunes keeps the page in the milliseconds and how many pages there are
// in the four digits below them, which nothing else uses: page 12 of 95 is 120095. A number without
// them was put there by another app and is left alone.

/// The server's number for [p]; 0 for no place.
int comicTicks(ComicPlace? p) => p == null || p.pages > 9999 ? 0 : p.page * 10000 + p.pages;

/// The place [ticks] says, or null when it isn't one of HomeTunes'.
ComicPlace? comicPlaceFrom(int ticks, {required int atMs}) {
  final page = ticks ~/ 10000, pages = ticks % 10000;
  return ticks <= 0 || page >= pages ? null : (page: page, down: 0, pages: pages, atMs: atMs);
}

const ComicHad _nothing = (finished: false, ticks: 0);

class _ComicsState {
  /// The server doesn't keep a position for a book: only finished marks go to and fro.
  bool noPages = false;

  List<JellyfinView> views = [];
  Set<String> hidden = {};

  /// Libraries already seen: later ones are left out and New until ticked (Part 8).
  Set<String>? seen;
  List<ComicBook> books = [];
  int? syncedMs;
  int? tookMs;
  String? error;
  String? status;

  Map<String, dynamic> toJson() => {
        'views': [for (final v in views) v.toJson()],
        if (hidden.isNotEmpty) 'hidden': hidden.toList()..sort(),
        if (seen != null) 'seen': seen!.toList()..sort(),
        'books': [for (final b in books) b.toJson()],
        'syncedMs': ?syncedMs,
        if (noPages) 'noPages': true,
      };

  static _ComicsState fromJson(Object? j) {
    final st = _ComicsState();
    if (j is! Map) return st;
    List<Object?> list(String k) => j[k] is List ? j[k] as List : const [];
    st.views = [for (final v in list('views')) ?JellyfinView.fromJson(v)];
    st.hidden = {for (final h in list('hidden')) if (h is String) h};
    st.seen = j['seen'] is List ? {for (final h in list('seen')) if (h is String) h} : null;
    st.books = [for (final b in list('books')) ?comicBookFromJson(b)];
    st.syncedMs = j['syncedMs'] is int ? j['syncedMs'] as int : null;
    st.noPages = j['noPages'] == true;
    return st;
  }
}

/// A cover to download: the item, the picture's tag and where it goes.
typedef ComicCover = ({String item, String tag, String file});

class JellyfinComics extends ChangeNotifier implements ServerReader {
  JellyfinComics({required this.storage, required this.comics, required this.servers, required this.host, required this.artDir, Storage? shared})
      : shared = shared ?? storage {
    comics.onMarked = _marked;
  }

  /// This person's data folder (server_comics.json).
  Storage storage;

  /// The data folder (with profiles off, the same as [storage]): [offlineFileName] is kept there.
  final Storage shared;
  final ComicsModel comics;
  final ServersModel servers;
  final JellyfinHost host;

  /// The data folder's art folder: covers go in `server-comic/<server>/`.
  final String artDir;

  static const fileName = 'server_comics.json';

  /// Covers are this wide.
  static const coverWidth = 600;

  /// What's asked about each book. The path gives the file's real name and folder.
  static const fields = ['Path', 'ParentId', 'Overview', 'ProductionYear', 'DateCreated'];

  final Map<String, _ComicsState> _state = {};
  bool _disposed = false;

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  _ComicsState _of(String id) => _state[id] ??= _ComicsState();
  String _pictureDir(String serverId) => p.join(artDir, 'server-comic', serverId);

  /// Whether [s] is read for manga and comics.
  static bool readsComics(ServerEntry s) => s.type == ServerType.jellyfin && s.uses.contains(MediaKind.comics);

  // ---- loading and saving ----

  Future<void> load() async {
    final j = await storage.read(fileName);
    if (j is Map && j['servers'] is Map) {
      for (final e in (j['servers'] as Map).entries) {
        if (e.key is String) _state[e.key as String] = _ComicsState.fromJson(e.value);
      }
    }
    _state.removeWhere((id, _) => servers.byId(id)?.type != ServerType.jellyfin);
    await _loadOffline();
    for (final id in {..._state.keys, ..._offline.keys}) {
      _show(id);
    }
    notifyListeners();
  }

  /// Puts what this person has from [serverId] in the tab: its comics while it's switched on, and the
  /// ones downloaded onto this device whatever happens to the server.
  void _show(String serverId) {
    final s = servers.byId(serverId);
    final books = s != null && readsComics(s) ? _state[serverId]?.books ?? const <ComicBook>[] : const <ComicBook>[];
    final have = {for (final b in books) b.id};
    final all = [...books, for (final b in _offline[serverId] ?? const <ComicBook>[]) if (!have.contains(b.id)) b];
    all.isEmpty ? comics.removeServerComics(serverId) : comics.setServerComics(serverId, all);
  }

  // ---- downloaded ones (step 4) ----
  // As with videos (the user, 8 Nov: "If content is downloaded onto the device it should be accessible
  // to all profiles"), what's known about them is kept for everyone, so they can be read by a profile
  // that isn't signed in to the server, and when the server has gone.

  /// {server: [book, …]}.
  static const offlineFileName = 'downloaded_comics.json';

  /// Whether a comic is downloaded, and its file (DownloadsModel; main.dart sets them).
  bool Function(String id)? isDownloaded;
  String? Function(String id)? downloadedFile;

  Map<String, List<ComicBook>> _offline = {};
  Timer? _offlineTimer;

  Future<void> _loadOffline() async {
    final j = await shared.read(offlineFileName);
    _offline = {
      if (j is Map)
        for (final e in j.entries)
          if (e.key is String && e.value is List)
            e.key as String: [for (final b in e.value as List) ?comicBookFromJson(b)],
    };
  }

  /// The downloads changed: a moment later the list of downloaded comics is brought up to date.
  void downloadsChanged() {
    _offlineTimer?.cancel();
    _offlineTimer = Timer(const Duration(seconds: 2), () => unawaited(rememberDownloaded()));
  }

  /// Brings [offlineFileName] up to date: the downloaded comics this person's servers know of, and
  /// the ones already remembered that are still downloaded.
  @visibleForTesting
  Future<void> rememberDownloaded() async {
    final done = isDownloaded;
    if (done == null || _disposed) return;
    final next = <String, List<ComicBook>>{};
    final seen = <String>{};
    for (final (server, books) in [
      for (final e in _state.entries) (e.key, e.value.books),
      for (final e in _offline.entries) (e.key, e.value),
    ]) {
      for (final b in books) {
        if (done(b.id) && seen.add(b.id)) (next[server] ??= []).add(b);
      }
    }
    Map<String, dynamic> json(Map<String, List<ComicBook>> m) => {
          for (final e in m.entries) e.key: [for (final b in e.value) b.toJson()],
        };
    final now = json(next), before = json(_offline);
    if (jsonEncode(now) == jsonEncode(before)) return;
    final changed = {...next.keys, ..._offline.keys};
    _offline = next;
    changed.forEach(_show);
    await shared.write(offlineFileName, now);
  }

  final Map<String, String> _downloadProblems = {};

  /// Why comic [id] couldn't be downloaded.
  String? downloadProblem(String id) => _downloadProblems[id];

  /// Where to download comic [id] from, or null ([downloadProblem] says why).
  Future<({String url, Map<String, String> headers})?> downloadRequest(String id) async {
    _downloadProblems.remove(id);
    final parts = remoteComicParts(id);
    final s = parts == null ? null : servers.byId(parts.server);
    if (parts == null || s == null) {
      _downloadProblems[id] = 'Its server was removed from Settings › Servers.';
      return null;
    }
    try {
      final c = await host.signedIn(s);
      return (url: '${c.downloadUri(parts.item)}', headers: c.mediaHeaders);
    } on JellyfinException catch (e) {
      _downloadProblems[id] = 'Can\'t download this from ${s.name}: ${e.message}';
      return null;
    }
  }

  /// Another person (profiles): what their own sign-ins read.
  Future<void> useStorage(Storage s) async {
    // What the last person downloaded stays everyone's.
    _offlineTimer?.cancel();
    await rememberDownloaded();
    for (final id in {..._state.keys, ..._offline.keys}) {
      comics.removeServerComics(id);
    }
    _state.clear();
    _sendTimer?.cancel();
    _sendTimer = null;
    _toSend.clear();
    _sentAt.clear();
    storage = s;
    await load();
  }

  Future<void> _save() => storage.write(fileName, {
        'servers': {for (final e in _state.entries) e.key: e.value.toJson()},
      });

  /// [serverId] was removed or switched off for comics: they leave the Digital Books tab, except the
  /// ones downloaded onto this device.
  Future<void> forget(String serverId, {bool removed = false}) async {
    await rememberDownloaded();
    removed ? _state.remove(serverId) : _state[serverId]?.books = [];
    _show(serverId);
    if (removed) await _tidyCovers(serverId, const {});
    if (_disposed) return;
    await _save();
    if (!_disposed) notifyListeners();
  }

  // ---- reading ----

  /// Reads [s]'s Books libraries with signed-in client [c] ([views]: every library the server
  /// has). Called by ServerVideosModel's sync. Never throws: a problem shows in [statusFor].
  Future<void> read(ServerEntry s, JellyfinClient c, List<JellyfinView> views) async {
    final started = now();
    final st = _of(s.id);
    st.views = [for (final v in views) if (v.holdsComics) v];
    st.seen = noteNewLibraries(st.seen, [for (final v in st.views) v.id], st.hidden);
    st.error = null;
    final watch = Stopwatch()..start();
    // Someone else was picked, or it was switched off, while this was reading: what it found isn't
    // theirs to see.
    bool stale() => _disposed || !identical(_state[s.id], st) || !readsComics(servers.byId(s.id) ?? s);
    try {
      final existing = await _picturesHere(s.id);
      final found = <String, ComicBook>{};
      final covers = <String, ComicCover>{};
      final marks = <String, ({bool played, int ticks, int? atMs})>{};
      for (final view in st.views) {
        if (st.hidden.contains(view.id)) continue;
        _say(st, 'Reading ${view.name}…');
        // The folders first: each one is a series.
        final folders = {
          for (final f in await host.cachedItems(s, c,
              key: '${view.id}-comicfolders', parentId: view.id, types: const ['Folder'], fields: const ['ParentId']))
            if (f['Id'] is String && f['Name'] is String && f['Name'] != view.name) f['Id'] as String: f['Name'] as String,
        };
        final items = await host.cachedItems(s, c,
            key: '${view.id}-comics',
            parentId: view.id,
            types: const ['Book'],
            fields: fields,
            onProgress: (done, total) => _say(st, 'Reading ${view.name} $done / $total'));
        for (final j in items) {
          final made = comicFromJellyfin(j, serverKey: s.id, viewId: view.id, folders: folders, pictureDir: _pictureDir(s.id));
          if (made == null) continue;
          if (j['UserData'] case final Map<Object?, Object?> data) marks['${j['Id']}'] = JellyfinClient.bookMarkFrom(data);
          final cover = made.cover;
          if (cover != null) covers[made.book.id] = cover;
          found[made.book.id] = cover != null && existing.contains(p.normalize(cover.file)) ? made.book.copyWith(cover: cover.file) : made.book;
        }
      }
      if (stale()) return;
      st.books = found.values.toList();
      st.syncedMs = now();
      st.tookMs = watch.elapsedMilliseconds;
      st.status = null;
      _show(s.id);
      // (A new cover or name of a downloaded one is remembered too.)
      if (_offline.containsKey(s.id)) downloadsChanged();
      await _merge(s.id, c, marks, readFrom: started);
      await _save();
      // How the server lists them, for when something looks wrong in the tab.
      PlaybackLog.add('Manga: read ${st.books.length} files, ${covers.length} with a cover, '
          '${st.books.where((b) => b.folderKey != null).length} in a folder');
      if (!_disposed) notifyListeners();
      await _fetchCovers(s, c, covers, existing, stale);
    } on JellyfinException catch (e) {
      st.error = 'Couldn\'t read its manga and comics: ${e.message}';
    } catch (e) {
      st.error = 'Couldn\'t read its manga and comics: ${'$e'.replaceAll(RegExp(r'\?[^\s)]*'), '')}';
    }
    st.status = null;
    if (!_disposed) notifyListeners();
  }

  void _say(_ComicsState st, String text) {
    st.status = text;
    if (!_disposed) notifyListeners();
  }

  Future<Set<String>> _picturesHere(String serverId) async {
    final out = <String>{};
    try {
      final dir = Directory(_pictureDir(serverId));
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          if (e is File && !e.path.endsWith('.tmp')) out.add(p.normalize(e.path));
        }
      }
    } catch (_) {}
    return out;
  }

  /// Downloads the covers not here yet, then puts them on their books. Ones no longer used go.
  Future<void> _fetchCovers(ServerEntry s, JellyfinClient c, Map<String, ComicCover> covers, Set<String> existing, bool Function() stale) async {
    final st = _of(s.id);
    final missing = [for (final v in covers.values) if (!existing.contains(p.normalize(v.file))) v];
    var got = 0;
    for (final (i, v) in missing.indexed) {
      if (stale()) return;
      if (i % 10 == 0) _say(st, 'Getting covers ${i + 1} / ${missing.length}');
      final bytes = await c.imageBytes(c.imageUri(v.item, 'Primary', tag: v.tag, maxWidth: coverWidth));
      if (bytes == null) continue;
      try {
        await Directory(p.dirname(v.file)).create(recursive: true);
        final tmp = File('${v.file}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(v.file);
        existing.add(p.normalize(v.file));
        got++;
      } catch (_) {}
    }
    if (stale()) return;
    if (got > 0) {
      st.books = [
        for (final b in st.books)
          if (covers[b.id] case final v? when existing.contains(p.normalize(v.file))) b.copyWith(cover: v.file) else b,
      ];
      _show(s.id);
      if (_offline.containsKey(s.id)) downloadsChanged();
      await _save();
    }
    await _tidyCovers(s.id, {for (final v in covers.values) p.normalize(v.file)});
  }

  /// Deletes [serverId]'s covers that aren't [wanted], nor a downloaded comic's.
  Future<void> _tidyCovers(String serverId, Set<String> used) async {
    try {
      final dir = Directory(_pictureDir(serverId));
      if (await dir.exists()) {
        final wanted = {
          ...used,
          for (final b in _offline[serverId] ?? const <ComicBook>[]) if (b.cover != null) p.normalize(b.cover!),
        };
        await for (final e in dir.list()) {
          if (e is File && !wanted.contains(p.normalize(e.path))) await e.delete();
        }
      }
    } catch (_) {}
  }

  // ---- finished marks and places, both ways (step 3) ----
  // Every device remembers what the server last had for each book ([ComicsModel.serverHad]), so for the
  // mark and the place it can tell a change made here from one made there. A mark changed on one side
  // goes to the other. A place changed on both: the newer one wins.

  /// What [c]'s user had on [serverId]; null until the marks were first put together. Books with
  /// nothing aren't listed.
  Map<String, ComicHad>? _hadBy(String serverId, JellyfinClient c) => comics.serverHad['$serverId/${c.userId}'];

  /// Changed here and not sent yet: server → items.
  final Map<String, Set<String>> _toSend = {};
  final Map<String, int> _sentAt = {};
  Timer? _sendTimer;
  bool _sendsSoon = false;
  Future<void>? _sending;

  /// How long a changed mark waits (so marking a whole series goes together), and a page turned.
  static Duration sendMarksAfter = const Duration(seconds: 1), sendPagesAfter = const Duration(seconds: 20);

  /// Between switching person's marks and switching to their servers, nothing is sent or taken.
  bool get _samePerson => identical(comics.storage, storage);

  void _marked(Iterable<String> ids, {required bool soon}) {
    for (final id in ids) {
      if (remoteComicParts(id) case final p?) (_toSend[p.server] ??= {}).add(p.item);
    }
    if (_disposed || _toSend.isEmpty || (_sendTimer != null && (_sendsSoon || !soon))) return;
    _sendTimer?.cancel();
    _sendsSoon = soon;
    _sendTimer = Timer(soon ? sendMarksAfter : sendPagesAfter, () => unawaited(sendMarks()));
  }

  /// Sends what changed here. Never throws: what couldn't go is put right at the next read.
  Future<void> sendMarks() async {
    await _sending;
    if (_toSend.isEmpty || _disposed) return;
    final job = _sending = _sendAll();
    await job;
    if (identical(_sending, job)) _sending = null;
  }

  Future<void> _sendAll() async {
    _sendTimer?.cancel();
    _sendTimer = null;
    if (!_samePerson) return;
    final all = {for (final e in _toSend.entries) e.key: {...e.value}};
    _toSend.clear();
    for (final MapEntry(key: serverId, value: items) in all.entries) {
      final s = servers.byId(serverId), st = _state[serverId];
      if (s == null || st == null || !readsComics(s)) continue;
      bool stale() => _disposed || !identical(_state[serverId], st) || !_samePerson;
      try {
        final c = await host.signedIn(s);
        // Not before the first read has put both sides together: something newer could be there.
        final had = _hadBy(serverId, c);
        if (had == null || stale()) continue;
        // A few at a time: marking a long series finished is a request for each.
        final left = [...items];
        await Future.wait([
          for (var n = 0; n < 4; n++)
            () async {
              while (left.isNotEmpty && !stale()) {
                await _sendOne(c, serverId, st, had, left.removeLast(), stale);
              }
            }(),
        ]);
      } on JellyfinException catch (e) {
        PlaybackLog.add('Digital Books: marks not sent (${e.message})');
      } catch (_) {}
      if (stale()) return;
      await comics.takeMarks(const {});
      await _save();
    }
  }

  Future<void> _sendOne(
      JellyfinClient c, String serverId, _ComicsState st, Map<String, ComicHad> had, String item, bool Function() stale) async {
    final id = remoteComicId(serverId, item);
    final mine = comics.markOf(id);
    final ticks = st.noPages ? 0 : comicTicks(mine.place);
    if ((had[item] ?? _nothing) == (finished: mine.finished, ticks: ticks)) return;
    final at = mine.place?.atMs ?? comics.finishedAt(id);
    // (From before it's asked, so a read going on now doesn't take the old mark for a change there.)
    _sentAt[id] = now();
    final ({bool played, int ticks, int? atMs})? has;
    try {
      has = await c.setBookMark(item, played: mine.finished, ticks: ticks, when: at == null ? null : DateTime.fromMillisecondsSinceEpoch(at));
    } on JellyfinException catch (e) {
      if (e.status == 404) return; // gone from the server
      rethrow;
    }
    if (stale()) return;
    _sentAt[id] = now();
    if (has != null && has.ticks != ticks && !st.noPages) {
      st.noPages = true;
      PlaybackLog.add('Digital Books: the server doesn\'t keep the page in a book, only finished marks');
    }
    _remember(had, item, (finished: has?.played ?? mine.finished, ticks: st.noPages ? 0 : ticks));
  }

  void _remember(Map<String, ComicHad> had, String item, ComicHad now) => now == _nothing ? had.remove(item) : had[item] = now;

  /// Puts what the server has ([marks], by item, asked for from [readFrom] on) together with what's
  /// here: changes there are taken, changes here are sent.
  Future<void> _merge(String serverId, JellyfinClient c, Map<String, ({bool played, int ticks, int? atMs})> marks, {required int readFrom}) async {
    final st = _state[serverId];
    if (st == null || !_samePerson) return;
    final had = comics.serverHad['$serverId/${c.userId}'] ??= {};
    final take = <String, ({bool finished, ComicPlace? place, int atMs})>{};
    final send = <String>[];
    for (final MapEntry(key: item, value: m) in marks.entries) {
      final id = remoteComicId(serverId, item);
      // Sent while this was being read: the read may have the old one.
      if ((_sentAt[id] ?? -1) >= readFrom) continue;
      final was = had[item] ?? _nothing;
      final mine = comics.markOf(id), at = m.atMs ?? 0;
      final myTicks = st.noPages ? 0 : comicTicks(mine.place);
      final place = st.noPages ? null : comicPlaceFrom(m.ticks, atMs: at);
      // Another app's number says nothing about the page: as if nothing changed there.
      final theirTicks = st.noPages ? 0 : (m.ticks == 0 || place != null ? m.ticks : was.ticks);
      final finished = mine.finished != was.finished ? mine.finished : m.played;
      final here = myTicks != was.ticks, there = theirTicks != was.ticks;
      final bool mineWins = here && (!there || myTicks == 0 || (mine.place?.atMs ?? 0) >= at);
      final ticks = mineWins ? myTicks : theirTicks;
      _remember(had, item, (finished: m.played, ticks: theirTicks));
      if (finished != mine.finished || ticks != myTicks) {
        take[id] = (finished: finished, place: ticks == myTicks ? mine.place : place, atMs: at == 0 ? now() : at);
      }
      if (finished != m.played || ticks != theirTicks) send.add(id);
    }
    await comics.takeMarks(take);
    if (send.isNotEmpty) _marked(send, soon: true);
  }

  /// Asks the server about one book as it's opened. Never throws.
  Future<void> _catchUp(ServerEntry s, String item) async {
    final st = _state[s.id];
    if (st == null || (_toSend[s.id]?.contains(item) ?? false)) return;
    final started = now();
    try {
      final c = host.clientNow(s.id) ?? await host.signedIn(s);
      if (_hadBy(s.id, c) == null) return;
      final m = await c.bookMark(item);
      if (m != null && !_disposed && identical(_state[s.id], st)) await _merge(s.id, c, {item: m}, readFrom: started);
    } catch (_) {}
  }

  // ---- opening one to read (step 2) ----

  /// Comics opened lately are kept, so going back to one is quick and works with the server off:
  /// up to this much, the oldest going first. (Downloading one is the way to keep it.)
  static const keepBytes = 500 << 20;

  String get _keptDir => p.join(p.dirname(artDir), 'comic-cache');

  /// Opens [b] for the reader. Throws [ComicException] with a sentence for the user.
  Future<ComicPages> open(ComicBook b) async {
    final parts = remoteComicParts(b.id);
    final s = parts == null ? null : servers.byId(parts.server);
    // Downloaded: it's read from here, server or not (step 4).
    if (downloadedFile?.call(b.id) case final file?) {
      final latest = s == null ? null : _catchUp(s, parts!.item).timeout(const Duration(milliseconds: 1500), onTimeout: () {});
      try {
        final pages = await ComicFile.open(path: file);
        await latest;
        return pages;
      } on ComicException {
        // Damaged: read from the server below, when it can be.
        if (s == null) throw const ComicException('The downloaded file is damaged. Remove the download and download it again.');
      }
    }
    if (parts == null || s == null) throw const ComicException('Its server was removed from Settings › Servers.');
    final path = p.join(_keptDir, '${parts.server}-${parts.item}'.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_'));
    // Read on another device since: it opens at that page.
    final latest = _catchUp(s, parts.item).timeout(const Duration(milliseconds: 1500), onTimeout: () {});
    if (await File(path).exists()) {
      try {
        final file = await ComicFile.open(path: path);
        await latest;
        // Used just now, so it's the last to go.
        await File(path).setLastModified(DateTime.now()).catchError((Object _) {});
        return file;
      } on ComicException {
        // Damaged on this device: fetched again below.
        try {
          await File(path).delete();
        } catch (_) {}
      }
    }
    await _tidyKept(path);
    unawaited(latest);
    Future<ComicPages> fetch() async {
      final JellyfinClient c;
      try {
        c = await host.signedIn(s);
      } on JellyfinException catch (e) {
        throw ComicException(e.message);
      }
      return ComicFile.open(path: path, url: c.downloadUri(parts.item), headers: c.mediaHeaders);
    }

    try {
      final file = await fetch();
      await latest;
      return file;
    } on ComicException catch (e) {
      if (!e.signedOut) rethrow;
      // The sign-in ran out: a read of the server signs in again, once.
      await host.sync(s);
      return fetch();
    }
  }

  /// Makes room in the kept comics, and clears what a crash left half-fetched.
  Future<void> _tidyKept(String keep) async {
    try {
      final dir = Directory(_keptDir);
      if (!await dir.exists()) return;
      final files = <(File, FileStat)>[];
      await for (final e in dir.list()) {
        if (e is! File) continue;
        if (e.path.endsWith('.part')) {
          await e.delete().catchError((Object _) => e);
        } else {
          files.add((e, await e.stat()));
        }
      }
      files.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
      var total = 0;
      for (final (f, st) in files) {
        total += st.size;
        if (total > keepBytes && f.path != keep) await f.delete().catchError((Object _) => f);
      }
    } catch (_) {}
  }

  // ---- ServerReader (Settings › Servers) ----

  @override
  MediaKind get readsKind => MediaKind.comics;

  @override
  bool reads(ServerEntry s) => readsComics(s);

  @override
  String statusFor(ServerEntry s) {
    final st = _state[s.id];
    if (!s.uses.contains(MediaKind.comics)) return 'Switch it on to show its Books library in the Digital Books tab.';
    if (st == null) return 'Not read yet.';
    if (st.status != null) return st.status!;
    if (st.error != null) return st.error!;
    if (st.syncedMs == null) return 'Not read yet.';
    final n = st.books.length;
    final hidden = st.hidden.isEmpty ? '' : ' · ${st.hidden.length} ${st.hidden.length == 1 ? 'library' : 'libraries'} left out';
    final d = Duration(milliseconds: max(0, now() - st.syncedMs!));
    final ago = d.inMinutes < 1
        ? 'just now'
        : d.inMinutes < 60
            ? '${d.inMinutes} min ago'
            : d.inHours < 24
                ? '${d.inHours} h ago'
                : '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
    final took = st.tookMs == null ? '' : ' in ${tookText(st.tookMs!)}';
    return 'Signed in as ${s.username} · $n ${n == 1 ? 'comic' : 'comics'}$hidden · read $ago$took';
  }

  @override
  bool? okFor(ServerEntry s) {
    final st = _state[s.id];
    if (st == null || st.status != null || !s.uses.contains(MediaKind.comics)) return null;
    if (st.error != null) return false;
    return st.syncedMs == null ? null : true;
  }

  @override
  bool isSyncing(ServerEntry s) => host.isSyncing(s);

  @override
  Future<void> sync(ServerEntry s) => host.sync(s);

  @override
  Future<void> signOut(ServerEntry s) => host.signOut(s);

  /// The server's Books libraries (as last read).
  List<JellyfinView> librariesOf(ServerEntry s) => List.unmodifiable(_state[s.id]?.views ?? const <JellyfinView>[]);

  @override
  List<ServerLibraryChoice> libraryChoicesOf(ServerEntry s) => [for (final v in librariesOf(s)) (id: v.id, name: v.name)];

  @override
  bool isLibraryShown(ServerEntry s, String id) => !(_state[s.id]?.hidden.contains(id) ?? false);

  @override
  Future<void> setLibraryShown(ServerEntry s, String id, bool shown) => setLibrariesShown(s, [id], shown);

  /// Shows or leaves out several libraries at once, then reads the server once.
  Future<void> setLibrariesShown(ServerEntry s, Iterable<String> ids, bool shown) async {
    final st = _of(s.id);
    var changed = false;
    for (final id in ids) {
      changed = (shown ? st.hidden.remove(id) : st.hidden.add(id)) || changed;
      st.seen?.add(id);
    }
    if (!_disposed) notifyListeners();
    await _save();
    if (changed) await host.sync(s);
  }

  /// Whether library [id] turned up since Libraries… was last looked at.
  bool isLibraryNew(ServerEntry s, String id) {
    final seen = _state[s.id]?.seen;
    return seen != null && !seen.contains(id);
  }

  /// Libraries… was closed: none of its libraries is New any more.
  Future<void> markLibrariesSeen(ServerEntry s) async {
    final st = _state[s.id];
    if (st == null || st.seen == null) return;
    final all = {for (final v in st.views) v.id};
    if (all.difference(st.seen!).isEmpty) return;
    st.seen!.addAll(all);
    if (!_disposed) notifyListeners();
    await _save();
  }

  @override
  void dispose() {
    _disposed = true;
    _sendTimer?.cancel();
    _offlineTimer?.cancel();
    if (comics.onMarked == _marked) comics.onMarked = null;
    super.dispose();
  }
}

/// The comic files HomeTunes can open.
const comicEndings = {'cbz', 'cbr', 'zip', 'rar'};

/// One Jellyfin book as a ComicBook, and its cover to download. Null when it isn't a comic (an
/// EPUB, a PDF). [folders]: the library's folders by id. Jellyfin turns a folder with one book in
/// it into the book itself, so such a book has no folder here and is a series on its own.
@visibleForTesting
({ComicBook book, ComicCover? cover})? comicFromJellyfin(
  Map<String, dynamic> j, {
  required String serverKey,
  required String viewId,
  required Map<String, String> folders,
  required String pictureDir,
}) {
  final id = j['Id'];
  final safe = RegExp(r'^[A-Za-z0-9-]{1,64}$');
  if (id is! String || j['Type'] != 'Book' || !safe.hasMatch(id)) return null;
  String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
  // The path is the server's own, with either kind of slash.
  final path = text(j['Path'])?.replaceAll('\\', '/');
  final parts = path == null ? const <String>[] : [for (final x in path.split('/')) if (x.isNotEmpty) x];
  final file = parts.isEmpty ? text(j['Name']) ?? 'Comic' : parts.last;
  final dot = file.lastIndexOf('.');
  if (parts.isNotEmpty && dot > 0 && !comicEndings.contains(file.substring(dot + 1).toLowerCase())) return null;
  final parent = text(j['ParentId']);
  String? folder = parent == null ? null : folders[parent];
  String? folderKey = folder == null ? null : '$serverKey|$parent';
  if (folder == null && parent != viewId && parts.length > 1 && folders.isEmpty) {
    // The server didn't list its folders: the path says which one it's in.
    folder = parts[parts.length - 2];
    folderKey = '$serverKey|$folder';
  }
  final tags = j['ImageTags'] is Map ? j['ImageTags'] as Map : const {};
  final tag = text(tags['Primary']);
  return (
    book: comicBook(
      id: remoteComicId(serverKey, id),
      file: file,
      folder: folder,
      folderKey: folderKey,
      year: j['ProductionYear'] is int ? j['ProductionYear'] as int : null,
      addedMs: DateTime.tryParse(text(j['DateCreated']) ?? '')?.millisecondsSinceEpoch ?? 0,
      overview: text(j['Overview'])?.replaceAll(RegExp(r'<[^>]*>'), ''),
    ),
    cover: tag == null
        ? null
        : (item: id, tag: tag, file: p.join(pictureDir, '$id-Primary-${tag.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}.jpg')),
  );
}

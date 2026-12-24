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

class _ComicsState {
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
    return st;
  }
}

/// A cover to download: the item, the picture's tag and where it goes.
typedef ComicCover = ({String item, String tag, String file});

class JellyfinComics extends ChangeNotifier implements ServerReader {
  JellyfinComics({required this.storage, required this.comics, required this.servers, required this.host, required this.artDir});

  /// This person's data folder (server_comics.json).
  Storage storage;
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
    for (final e in _state.entries) {
      final s = servers.byId(e.key);
      if (s != null && readsComics(s) && e.value.books.isNotEmpty) comics.setServerComics(e.key, e.value.books);
    }
    notifyListeners();
  }

  /// Another person (profiles): what their own sign-ins read.
  Future<void> useStorage(Storage s) async {
    for (final id in _state.keys) {
      comics.removeServerComics(id);
    }
    _state.clear();
    storage = s;
    await load();
  }

  Future<void> _save() => storage.write(fileName, {
        'servers': {for (final e in _state.entries) e.key: e.value.toJson()},
      });

  /// [serverId] was removed or switched off for comics: they leave the Digital Books tab.
  Future<void> forget(String serverId, {bool removed = false}) async {
    comics.removeServerComics(serverId);
    if (removed) {
      _state.remove(serverId);
      try {
        final dir = Directory(_pictureDir(serverId));
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    }
    if (_disposed) return;
    await _save();
    if (!_disposed) notifyListeners();
  }

  // ---- reading ----

  /// Reads [s]'s Books libraries with signed-in client [c] ([views]: every library the server
  /// has). Called by ServerVideosModel's sync. Never throws: a problem shows in [statusFor].
  Future<void> read(ServerEntry s, JellyfinClient c, List<JellyfinView> views) async {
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
      comics.setServerComics(s.id, st.books);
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
      comics.setServerComics(s.id, st.books);
      await _save();
    }
    try {
      final dir = Directory(_pictureDir(s.id));
      if (await dir.exists()) {
        final wanted = {for (final v in covers.values) p.normalize(v.file)};
        await for (final e in dir.list()) {
          if (e is File && !wanted.contains(p.normalize(e.path))) await e.delete();
        }
      }
    } catch (_) {}
  }

  // ---- opening one to read (step 2) ----

  /// Comics opened lately are kept, so going back to one is quick and works with the server off:
  /// up to this much, the oldest going first. (Save to read offline, step 4, is the way to keep one.)
  static const keepBytes = 500 << 20;

  String get _keptDir => p.join(p.dirname(artDir), 'comic-cache');

  /// Opens [b] for the reader. Throws [ComicException] with a sentence for the user.
  Future<ComicPages> open(ComicBook b) async {
    final parts = remoteComicParts(b.id);
    final s = parts == null ? null : servers.byId(parts.server);
    if (parts == null || s == null) throw const ComicException('Its server was removed from Settings › Servers.');
    final path = p.join(_keptDir, '${parts.server}-${parts.item}'.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_'));
    if (await File(path).exists()) {
      try {
        final file = await ComicFile.open(path: path);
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
      return await fetch();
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

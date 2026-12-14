// Music from Jellyfin servers (Part 5 step 1, 12 Dec 2026; plan:
// claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 5). The user (10 Dec): "Jellyfin can stream and has
// music on there now; we, the server system in HomeTunes, should pull from it", keeping the music
// server too, with duplicates hidden.
//
// A Jellyfin server switched on for Music in Settings › Servers is read by ServerVideosModel's
// sync (one sign-in, one schedule, as for its videos), which hands this the signed-in client:
//   - Every song in the server's music libraries (all but the ones left out under Libraries…)
//     becomes a Track `jfm:<server>:<item>` (remote_music.dart): title, artists, album, album
//     artist, track and disc numbers, year, genres, length. The album's cover is downloaded into
//     `<data>/art/server-music/<server>/` (the media controls never get an address).
//   - LibraryModel shows them with the rest; songs the music server has too are shown once
//     (LibraryModel._matchDuplicates).
//   - What was read is kept in server_music.json (this person's), so the songs are there at once
//     next time.
//   - Playing: the original file (`/Audio/<id>/stream`), with the sign-in in the Authorization
//     header (EngineMedia.headers), never in the address.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/track.dart';
import '../services/jellyfin_client.dart';
import '../services/storage.dart';
import 'library_model.dart';
import 'remote_music.dart';
import 'server_reader.dart';
import 'servers_model.dart';

/// What JellyfinMusic needs from what signs in to the Jellyfin servers (ServerVideosModel).
abstract class JellyfinHost {
  /// A signed-in client for [s] (signing in when needed). Throws when it can't.
  Future<JellyfinClient> signedIn(ServerEntry s);

  /// [serverId]'s client when it's signed in now, else null.
  JellyfinClient? clientNow(String serverId);

  Future<void> sync(ServerEntry s);
  bool isSyncing(ServerEntry s);
  Future<void> signOut(ServerEntry s);

  /// Everything of [types] in library [parentId], read the fast way when it can be (Part 8:
  /// JellyfinReadCache keeps what was read and asks only for what changed).
  Future<List<Map<String, dynamic>>> cachedItems(
    ServerEntry s,
    JellyfinClient c, {
    required String key,
    required String parentId,
    required List<String> types,
    required List<String> fields,
    JellyfinProgress? onProgress,
  });
}

class _MusicState {
  List<JellyfinView> views = [];
  Set<String> hidden = {};

  /// Libraries already seen (Part 8): later ones are left out and New until ticked.
  Set<String>? seen;
  List<Track> tracks = [];

  /// Each song's file type ("flac", "mp3"), by item id.
  Map<String, String> ext = {};
  int? syncedMs;
  String? error;
  String? status;

  /// How long the last read took (Part 8), shown on the card.
  int? tookMs;

  Map<String, dynamic> toJson() => {
        'views': [for (final v in views) v.toJson()],
        if (hidden.isNotEmpty) 'hidden': hidden.toList()..sort(),
        if (seen != null) 'seen': seen!.toList()..sort(),
        'tracks': [for (final t in tracks) t.toJson()],
        if (ext.isNotEmpty) 'ext': ext,
        'syncedMs': ?syncedMs,
      };

  static _MusicState fromJson(Object? j) {
    final st = _MusicState();
    if (j is! Map) return st;
    st.views = [for (final v in j['views'] is List ? j['views'] as List : const []) ?JellyfinView.fromJson(v)];
    st.hidden = {for (final h in j['hidden'] is List ? j['hidden'] as List : const []) if (h is String) h};
    st.seen = j['seen'] is List ? {for (final h in j['seen'] as List) if (h is String) h} : null;
    st.tracks = [
      for (final t in j['tracks'] is List ? j['tracks'] as List : const [])
        if (t is Map) ?_trackOrNull(t),
    ];
    st.ext = {
      if (j['ext'] is Map)
        for (final e in (j['ext'] as Map).entries)
          if (e.key is String && e.value is String) e.key as String: e.value as String,
    };
    st.syncedMs = j['syncedMs'] is int ? j['syncedMs'] as int : null;
    return st;
  }

  static Track? _trackOrNull(Map t) {
    try {
      final track = Track.fromJson(Map<String, dynamic>.from(t));
      return isRemoteMusicId(track.id) ? track : null;
    } catch (_) {
      return null;
    }
  }
}

class JellyfinMusic extends ChangeNotifier implements RemoteMusicSource, ServerReader {
  JellyfinMusic({required this.storage, required this.library, required this.servers, required this.host, required this.artDir}) {
    library.remoteMusic = this;
  }

  /// This person's data folder (server_music.json).
  Storage storage;
  final LibraryModel library;
  final ServersModel servers;
  final JellyfinHost host;

  /// The data folder's art folder: album covers go in `server-music/<server>/`.
  final String artDir;

  static const fileName = 'server_music.json';

  final Map<String, _MusicState> _state = {};
  bool _disposed = false;

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  _MusicState _of(String id) => _state[id] ??= _MusicState();

  String _pictureDir(String serverId) => p.join(artDir, 'server-music', serverId);

  /// Whether [s] is read for music.
  static bool readsMusic(ServerEntry s) => s.type == ServerType.jellyfin && s.uses.contains(MediaKind.music);

  // ---- loading and saving ----

  Future<void> load() async {
    final j = await storage.read(fileName);
    if (j is Map && j['servers'] is Map) {
      for (final e in (j['servers'] as Map).entries) {
        if (e.key is String) _state[e.key as String] = _MusicState.fromJson(e.value);
      }
    }
    _state.removeWhere((id, _) => servers.byId(id)?.type != ServerType.jellyfin);
    for (final e in _state.entries) {
      final s = servers.byId(e.key);
      if (s != null && readsMusic(s) && e.value.tracks.isNotEmpty) await library.setServerMusicTracks(e.key, e.value.tracks);
    }
    notifyListeners();
  }

  /// Another person (profiles): their own sign-ins and what they read.
  Future<void> useStorage(Storage s) async {
    for (final id in _state.keys) {
      library.removeServerMusicTracks(id);
    }
    _state.clear();
    storage = s;
    await load();
  }

  Future<void> _save() => storage.write(fileName, {
        'servers': {for (final e in _state.entries) e.key: e.value.toJson()},
      });

  /// [s] was removed or switched off for music: its songs leave the library.
  Future<void> forget(String serverId, {bool removed = false}) async {
    library.removeServerMusicTracks(serverId);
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

  /// Reads [s]'s music libraries with signed-in client [c] ([views]: every library the server
  /// has). Called by ServerVideosModel's sync. Never throws: a problem shows in [statusFor].
  Future<void> read(ServerEntry s, JellyfinClient c, List<JellyfinView> views) async {
    final st = _of(s.id);
    st.views = [for (final v in views) if (v.holdsMusic) v];
    // A library made after the first read waits until it's ticked (Part 8).
    st.seen = noteNewLibraries(st.seen, [for (final v in st.views) v.id], st.hidden);
    st.error = null;
    final watch = Stopwatch()..start();
    try {
      final found = <Track>[];
      final ext = <String, String>{};
      final covers = <String, ({String item, String tag})>{};
      final existing = await _picturesHere(s.id);
      for (final view in st.views) {
        if (st.hidden.contains(view.id)) continue;
        st.status = 'Reading ${view.name}…';
        if (!_disposed) notifyListeners();
        final items = await host.cachedItems(
          s,
          c,
          key: '${view.id}-songs',
          parentId: view.id,
          types: const ['Audio'],
          fields: JellyfinClient.musicFields,
          onProgress: (done, total) {
            st.status = 'Reading ${view.name} $done / $total';
            if (!_disposed) notifyListeners();
          },
        );
        var n = 0;
        for (final j in items) {
          if (++n % 500 == 0) await Future<void>.delayed(Duration.zero);
          final made = trackFromJellyfin(j, serverKey: s.id, pictureDir: _pictureDir(s.id), existing: existing);
          if (made == null) continue;
          found.add(made.track);
          if (made.ext != null) ext[made.track.remoteId!] = made.ext!;
          if (made.cover != null) covers[made.cover!.file] = (item: made.cover!.item, tag: made.cover!.tag);
        }
      }
      st.tracks = found;
      st.ext = ext;
      st.syncedMs = now();
      st.tookMs = watch.elapsedMilliseconds;
      st.status = null;
      await library.setServerMusicTracks(s.id, found);
      await _save();
      if (!_disposed) notifyListeners();
      await _fetchCovers(s, c, covers, existing);
    } on JellyfinException catch (e) {
      st.status = null;
      st.error = 'Couldn\'t read its music: ${e.message}';
    } catch (e) {
      st.status = null;
      st.error = 'Couldn\'t read its music: ${'$e'.replaceAll(RegExp(r'\?[^\s)]*'), '')}';
    }
    if (!_disposed) notifyListeners();
  }

  Future<Set<String>> _picturesHere(String serverId) async {
    final out = <String>{};
    try {
      final dir = Directory(_pictureDir(serverId));
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          if (e is File) out.add(p.normalize(e.path));
        }
      }
    } catch (_) {}
    return out;
  }

  /// Downloads the album covers not here yet, then puts them on the songs. Covers no longer used go.
  Future<void> _fetchCovers(ServerEntry s, JellyfinClient c, Map<String, ({String item, String tag})> covers, Set<String> existing) async {
    final st = _of(s.id);
    final missing = [for (final e in covers.entries) if (!existing.contains(p.normalize(e.key))) e];
    var got = 0, tried = 0;
    for (final e in missing) {
      if (_disposed || _state[s.id] != st) return;
      if (tried++ % 20 == 0) {
        st.status = 'Getting album covers $tried / ${missing.length}';
        notifyListeners();
      }
      final bytes = await c.imageBytes(c.imageUri(e.value.item, 'Primary', tag: e.value.tag, maxWidth: coverWidth));
      if (bytes == null) continue;
      try {
        await Directory(p.dirname(e.key)).create(recursive: true);
        final tmp = File('${e.key}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(e.key);
        existing.add(p.normalize(e.key));
        got++;
      } catch (_) {}
    }
    if (st.status != null) st.status = null;
    if (got > 0) {
      // Put the covers on the songs that were waiting for them.
      st.tracks = [
        for (final t in st.tracks)
          if (t.art == null && _hasCover(t, existing)) t.copyWith(art: _coverFiles[t.id]) else t,
      ];
      await library.setServerMusicTracks(s.id, st.tracks);
      await _save();
    }
    try {
      final dir = Directory(_pictureDir(s.id));
      if (await dir.exists()) {
        final wanted = {for (final f in covers.keys) p.normalize(f)};
        await for (final e in dir.list()) {
          if (e is File && !wanted.contains(p.normalize(e.path))) await e.delete();
        }
      }
    } catch (_) {}
    if (!_disposed) notifyListeners();
  }

  bool _hasCover(Track t, Set<String> existing) {
    final f = _coverFiles[t.id];
    return f != null && existing.contains(p.normalize(f));
  }

  /// Each song's cover file (once read), whether it's downloaded yet or not.
  final Map<String, String> _coverFiles = {};

  /// Album covers are this wide.
  static const coverWidth = 600;

  /// One Jellyfin song as a Track, its file type and its cover; null when it isn't a song.
  ({Track track, String? ext, ({String item, String tag, String file})? cover})? trackFromJellyfin(
    Map<String, dynamic> j, {
    required String serverKey,
    required String pictureDir,
    Set<String> existing = const {},
  }) {
    final made = jellyfinTrack(j, serverKey: serverKey, pictureDir: pictureDir, existing: existing);
    if (made?.cover != null) _coverFiles[made!.track.id] = made.cover!.file;
    return made;
  }

  // ---- playing (RemoteMusicSource) ----

  @override
  Future<bool> prepare(Track t) async {
    final parts = remoteMusicParts(t.id);
    final s = parts == null ? null : servers.byId(parts.server);
    if (s == null) return false;
    if (host.clientNow(s.id) != null) return true;
    try {
      await host.signedIn(s);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  RemoteMusicStream? streamFor(Track t) {
    final parts = remoteMusicParts(t.id);
    if (parts == null) return null;
    final c = host.clientNow(parts.server);
    if (c == null) return null;
    final ext = _state[parts.server]?.ext[parts.item] ?? '';
    return (url: c.audioUri(parts.item, container: ext).toString(), headers: c.mediaHeaders, ext: ext);
  }

  @override
  String? problemFor(Track t) {
    final parts = remoteMusicParts(t.id);
    if (parts == null) return null;
    if (servers.byId(parts.server) == null) return 'Its Jellyfin server was removed from Settings › Servers.';
    return host.clientNow(parts.server) == null ? 'The Jellyfin server isn\'t signed in or can\'t be reached.' : null;
  }

  // ---- ServerReader (Settings › Servers) ----

  @override
  MediaKind get readsKind => MediaKind.music;

  @override
  bool reads(ServerEntry s) => readsMusic(s);

  /// How many songs [s] gave.
  int countOf(ServerEntry s) => _state[s.id]?.tracks.length ?? 0;

  @override
  String statusFor(ServerEntry s) {
    final st = _state[s.id];
    if (!s.uses.contains(MediaKind.music)) return 'Switch it on to add its music to your library.';
    if (st == null) return 'Not read yet.';
    if (st.status != null) return st.status!;
    if (st.error != null) return st.error!;
    if (st.syncedMs == null) return 'Not read yet.';
    final n = st.tracks.length;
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
    return 'Signed in as ${s.username} · $n ${n == 1 ? 'song' : 'songs'}$hidden · read $ago$took';
  }

  @override
  bool? okFor(ServerEntry s) {
    final st = _state[s.id];
    if (st == null || st.status != null || !s.uses.contains(MediaKind.music)) return null;
    if (st.error != null) return false;
    return st.syncedMs == null ? null : true;
  }

  @override
  bool isSyncing(ServerEntry s) => host.isSyncing(s);

  @override
  Future<void> sync(ServerEntry s) => host.sync(s);

  @override
  Future<void> signOut(ServerEntry s) => host.signOut(s);

  @override
  List<ServerLibraryChoice> libraryChoicesOf(ServerEntry s) => [for (final v in _state[s.id]?.views ?? const <JellyfinView>[]) (id: v.id, name: v.name)];

  @override
  bool isLibraryShown(ServerEntry s, String id) => !(_state[s.id]?.hidden.contains(id) ?? false);

  @override
  Future<void> setLibraryShown(ServerEntry s, String id, bool shown) => setLibrariesShown(s, [id], shown);

  /// The server's music libraries (as last read).
  List<JellyfinView> librariesOf(ServerEntry s) => List.unmodifiable(_state[s.id]?.views ?? const <JellyfinView>[]);

  /// Shows or leaves out several libraries at once, then reads the server once (Part 8).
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

  /// Whether music library [id] turned up since Libraries… was last looked at (Part 8).
  bool isLibraryNew(ServerEntry s, String id) {
    final seen = _state[s.id]?.seen;
    return seen != null && !seen.contains(id);
  }

  /// Libraries… was closed: none of its music libraries is New any more.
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

/// One Jellyfin song as a Track (Part 5): its file type, and its album's cover to download
/// (`[pictureDir]/<item>-Primary-<tag>.jpg`; on the Track once it's in [existing]). Null when [j]
/// isn't a song.
@visibleForTesting
({Track track, String? ext, ({String item, String tag, String file})? cover})? jellyfinTrack(
  Map<String, dynamic> j, {
  required String serverKey,
  required String pictureDir,
  Set<String> existing = const {},
}) {
  final id = j['Id'];
  if (id is! String || j['Type'] != 'Audio' || !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id)) return null;
  String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
  final artists = j['Artists'] is List ? [for (final a in j['Artists'] as List) ?text(a)] : const <String>[];
  final albumArtist = text(j['AlbumArtist']);
  final artist = artists.isNotEmpty ? artists.join(', ') : (albumArtist ?? 'Unknown artist');
  final genres = j['Genres'] is List ? [for (final g in j['Genres'] as List) ?text(g)] : const <String>[];
  final sources = j['MediaSources'] is List ? j['MediaSources'] as List : const [];
  final source = sources.isNotEmpty && sources.first is Map ? sources.first as Map : const {};
  var ext = (source['Container'] ?? j['Container'] ?? '').toString().split(',').first.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(ext)) ext = '';
  final ticks = j['RunTimeTicks'];
  // The album's cover, else the song's own picture.
  final tags = j['ImageTags'] is Map ? j['ImageTags'] as Map : const {};
  final albumId = text(j['AlbumId']), albumTag = text(j['AlbumPrimaryImageTag']);
  final coverItem = albumId != null && albumTag != null ? albumId : (tags['Primary'] is String ? id : null);
  final coverTag = albumId != null && albumTag != null ? albumTag : (tags['Primary'] is String ? tags['Primary'] as String : null);
  final cover = coverItem == null || coverTag == null || !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(coverItem)
      ? null
      : (
          item: coverItem,
          tag: coverTag,
          file: p.join(pictureDir, '$coverItem-Primary-${coverTag.replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}.jpg'),
        );
  final track = Track(
    id: remoteMusicId(serverKey, id),
    source: TrackSource.server,
    title: text(j['Name']) ?? 'Song',
    artist: artist,
    album: text(j['Album']) ?? '',
    albumArtist: albumArtist ?? artist,
    trackNumber: j['IndexNumber'] is int ? j['IndexNumber'] as int : null,
    discNumber: j['ParentIndexNumber'] is int ? j['ParentIndexNumber'] as int : null,
    year: j['ProductionYear'] is int ? j['ProductionYear'] as int : null,
    genre: genres.isEmpty ? null : genres.join(', '),
    duration: ticks is int && ticks > 0 ? Duration(microseconds: ticks ~/ 10) : Duration.zero,
    remoteId: id,
    art: cover != null && existing.contains(p.normalize(cover.file)) ? cover.file : null,
  );
  return (track: track, ext: ext.isEmpty ? null : ext, cover: cover);
}

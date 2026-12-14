// Choosing which Jellyfin playlists HomeTunes pulls (Part 8 step 1, 14 Dec 2026; plan:
// claude/16_JELLYFIN_PLAYLISTS_PLAN.md). The user (14 Dec): "choose via a filter system what
// playlists are pulled from a Jellyfin server (only show those the account is allowed to see)",
// with new playlists waiting until they're ticked.
//
// A Jellyfin server switched on for Music or Videos is read by ServerVideosModel's sync, which
// hands this the signed-in client after the music:
//   - Every playlist the signed-in account may see: its own and public ones. The server answers
//     for that user only, so another account's private playlists never come back, and a
//     playlist's items only come from libraries that account may open.
//   - Each is Songs, Videos or Mixed (Jellyfin's MediaType), with how many items and whether
//     it's public.
//   - Ticked playlists have their items read, in the playlist's own order. Nothing is shown until
//     a playlist is ticked (steps 2 and 3 show them in Library › Playlists and Videos).
//   - Playlists that turn up after the first read are marked New until Playlists… is closed.
//   - Kept per person (profiles: each profile's own sign-in and ticks) in server_playlists.json.
import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../services/jellyfin_client.dart';
import '../services/storage.dart';
import 'server_music.dart' show JellyfinHost;
import 'servers_model.dart';

/// What a playlist holds.
enum PlaylistKind {
  songs('Songs'),
  videos('Videos'),
  mixed('Mixed');

  const PlaylistKind(this.label);
  final String label;

  static PlaylistKind of(Object? mediaType) => switch (mediaType) {
        'Audio' => songs,
        'Video' => videos,
        _ => mixed,
      };
}

/// One item of a playlist, in the playlist's order.
@immutable
class ServerPlaylistItem {
  const ServerPlaylistItem({required this.id, required this.type, required this.name});

  /// The item's Jellyfin id.
  final String id;

  /// Jellyfin's type: Audio, Movie, Episode, Video, MusicVideo…
  final String type;
  final String name;

  bool get isSong => type == 'Audio';
  bool get isVideo => const {'Movie', 'Episode', 'Video', 'MusicVideo'}.contains(type);

  Map<String, dynamic> toJson() => {'id': id, 'type': type, 'name': name};

  static ServerPlaylistItem? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['type'] is! String) return null;
    return ServerPlaylistItem(id: j['id'] as String, type: j['type'] as String, name: (j['name'] as String?) ?? '');
  }
}

/// One of the server's playlists, as the signed-in account sees it.
@immutable
class ServerPlaylist {
  const ServerPlaylist({required this.id, required this.name, required this.kind, this.count = 0, this.public, this.imageTag});
  final String id;
  final String name;
  final PlaylistKind kind;

  /// How many items it has (as the server counts them).
  final int count;

  /// Public ("Allow public access") or private; null when the server doesn't say.
  final bool? public;

  /// Its picture's tag on the server, if it has one.
  final String? imageTag;

  ServerPlaylist withPublic(bool? p) => ServerPlaylist(id: id, name: name, kind: kind, count: count, public: p, imageTag: imageTag);

  /// "Songs · 42 items · Public"
  String get summary => [
        kind.label,
        '$count ${count == 1 ? 'item' : 'items'}',
        if (public != null) public! ? 'Public' : 'Private',
      ].join(' · ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'kind': kind.name,
        'count': count,
        'public': ?public,
        'imageTag': ?imageTag,
      };

  static ServerPlaylist? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return ServerPlaylist(
      id: j['id'] as String,
      name: (j['name'] as String?) ?? '',
      kind: PlaylistKind.values.where((k) => k.name == j['kind']).firstOrNull ?? PlaylistKind.mixed,
      count: j['count'] is int ? j['count'] as int : 0,
      public: j['public'] is bool ? j['public'] as bool : null,
      imageTag: j['imageTag'] is String ? j['imageTag'] as String : null,
    );
  }

  /// One of the server's answers as a playlist; null when it isn't one.
  static ServerPlaylist? fromJellyfin(Map<String, dynamic> j) {
    final id = j['Id'];
    if (id is! String || !_idOk(id)) return null;
    if (j['Type'] != null && j['Type'] != 'Playlist') return null;
    final tags = j['ImageTags'] is Map ? j['ImageTags'] as Map : const {};
    final name = j['Name'] is String && (j['Name'] as String).trim().isNotEmpty ? (j['Name'] as String).trim() : 'Playlist';
    return ServerPlaylist(
      id: id,
      name: name,
      kind: PlaylistKind.of(j['MediaType']),
      count: j['ChildCount'] is int ? j['ChildCount'] as int : 0,
      imageTag: tags['Primary'] is String ? tags['Primary'] as String : null,
    );
  }
}

bool _idOk(String id) => RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id);

class _ListsState {
  List<ServerPlaylist> all = [];
  Set<String> chosen = {};

  /// Playlists already seen (the rest are New). Null until the first read.
  Set<String>? seen;
  Map<String, List<ServerPlaylistItem>> items = {};
  int? syncedMs;
  String? error;
  String? status;

  /// When every playlist was last asked whether it's public (Part 8: new ones are asked at each
  /// read, all of them once a day).
  int? publicMs;

  Map<String, dynamic> toJson() => {
        'publicMs': ?publicMs,
        'all': [for (final p in all) p.toJson()],
        if (chosen.isNotEmpty) 'chosen': chosen.toList()..sort(),
        if (seen != null) 'seen': seen!.toList()..sort(),
        if (items.isNotEmpty) 'items': {for (final e in items.entries) e.key: [for (final i in e.value) i.toJson()]},
        'syncedMs': ?syncedMs,
      };

  static _ListsState fromJson(Object? j) {
    final st = _ListsState();
    if (j is! Map) return st;
    List<Object?> list(Object? v) => v is List ? v : const [];
    st.all = [for (final p in list(j['all'])) ?ServerPlaylist.fromJson(p)];
    st.chosen = {for (final c in list(j['chosen'])) if (c is String) c};
    st.seen = j['seen'] is List ? {for (final c in list(j['seen'])) if (c is String) c} : null;
    if (j['items'] is Map) {
      for (final e in (j['items'] as Map).entries) {
        if (e.key is! String) continue;
        st.items[e.key as String] = [for (final i in list(e.value)) ?ServerPlaylistItem.fromJson(i)];
      }
    }
    st.syncedMs = j['syncedMs'] is int ? j['syncedMs'] as int : null;
    st.publicMs = j['publicMs'] is int ? j['publicMs'] as int : null;
    return st;
  }
}

class JellyfinPlaylists extends ChangeNotifier {
  JellyfinPlaylists({required this.storage, required this.servers, required this.host});

  /// This person's data folder (server_playlists.json).
  Storage storage;
  final ServersModel servers;
  final JellyfinHost host;

  static const fileName = 'server_playlists.json';

  /// How many playlists are asked whether they're public at once.
  static const askAtOnce = 6;

  /// How often every playlist is asked again whether it's public.
  static const publicEvery = Duration(hours: 24);

  final Map<String, _ListsState> _state = {};
  bool _disposed = false;

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  _ListsState _of(String id) => _state[id] ??= _ListsState();

  /// Whether [s]'s playlists are read: a Jellyfin server switched on for Music or Videos.
  static bool readsPlaylists(ServerEntry s) =>
      s.type == ServerType.jellyfin && (s.uses.contains(MediaKind.music) || s.uses.contains(MediaKind.videos));

  // ---- loading and saving ----

  Future<void> load() async {
    final j = await storage.read(fileName);
    if (j is Map && j['servers'] is Map) {
      for (final e in (j['servers'] as Map).entries) {
        if (e.key is String) _state[e.key as String] = _ListsState.fromJson(e.value);
      }
    }
    _state.removeWhere((id, _) => servers.byId(id)?.type != ServerType.jellyfin);
    notifyListeners();
  }

  /// Another person (profiles): their own sign-ins and ticks.
  Future<void> useStorage(Storage s) async {
    _state.clear();
    storage = s;
    await load();
  }

  Future<void> _save() async {
    if (_disposed) return;
    await storage.write(fileName, {
      'servers': {for (final e in _state.entries) e.key: e.value.toJson()},
    });
  }

  /// [serverId] was removed: its playlists and ticks go. (Switched off or signed out: they stay,
  /// for switching back.)
  Future<void> forget(String serverId) async {
    if (_state.remove(serverId) == null) return;
    await _save();
    if (!_disposed) notifyListeners();
  }

  // ---- what Playlists… and the tabs see ----

  /// Every playlist [s]'s account may see, A–Z (as last read).
  List<ServerPlaylist> playlistsOf(ServerEntry s) => List.unmodifiable(_state[s.id]?.all ?? const <ServerPlaylist>[]);

  bool isChosen(ServerEntry s, String id) => _state[s.id]?.chosen.contains(id) ?? false;

  /// Whether [id] turned up since Playlists… was last looked at.
  bool isNew(ServerEntry s, String id) {
    final seen = _state[s.id]?.seen;
    return seen != null && !seen.contains(id);
  }

  int newCount(ServerEntry s) => [for (final p in playlistsOf(s)) if (isNew(s, p.id)) p].length;
  int chosenCount(ServerEntry s) => [for (final p in playlistsOf(s)) if (isChosen(s, p.id)) p].length;

  /// The ticked playlists of every server, with their items (steps 2 and 3 show these).
  List<({ServerEntry server, ServerPlaylist playlist, List<ServerPlaylistItem> items})> get chosen => [
        for (final e in _state.entries)
          if (servers.byId(e.key) case final s? when readsPlaylists(s))
            for (final p in e.value.all)
              if (e.value.chosen.contains(p.id)) (server: s, playlist: p, items: List.unmodifiable(e.value.items[p.id] ?? const <ServerPlaylistItem>[])),
      ];

  /// A ticked playlist's items, in order (empty until read).
  List<ServerPlaylistItem> itemsOf(ServerEntry s, String id) => List.unmodifiable(_state[s.id]?.items[id] ?? const <ServerPlaylistItem>[]);

  /// A line about [s]'s playlists ("12 playlists · 3 ticked · 2 new · read 5 min ago").
  String statusFor(ServerEntry s) {
    final st = _state[s.id];
    if (st == null) return 'Not read yet. Use Sync now to read the server.';
    if (st.status != null) return st.status!;
    if (st.error != null) return st.error!;
    if (st.syncedMs == null) return 'Not read yet. Use Sync now to read the server.';
    final n = st.all.length, ticked = chosenCount(s), fresh = newCount(s);
    final d = Duration(milliseconds: max(0, now() - st.syncedMs!));
    final ago = d.inMinutes < 1
        ? 'just now'
        : d.inMinutes < 60
            ? '${d.inMinutes} min ago'
            : d.inHours < 24
                ? '${d.inHours} h ago'
                : '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
    return [
      '$n ${n == 1 ? 'playlist' : 'playlists'}',
      '$ticked ticked',
      if (fresh > 0) '$fresh new',
      'read $ago',
    ].join(' · ');
  }

  bool isSyncing(ServerEntry s) => host.isSyncing(s);
  Future<void> sync(ServerEntry s) => host.sync(s);

  // ---- choosing ----

  /// Ticks or unticks [ids]. A ticked playlist's items are read straight away (without reading
  /// the whole server again); an unticked one's are forgotten.
  Future<void> setChosen(ServerEntry s, Iterable<String> ids, bool on) async {
    final st = _of(s.id);
    final known = {for (final p in st.all) p.id};
    final changed = <String>[];
    for (final id in ids) {
      if (!known.contains(id)) continue;
      if (on ? st.chosen.add(id) : st.chosen.remove(id)) changed.add(id);
      if (!on) st.items.remove(id);
      st.seen?.add(id);
    }
    if (changed.isEmpty) return;
    if (!_disposed) notifyListeners();
    await _save();
    if (!on) return;
    try {
      final c = host.clientNow(s.id) ?? await host.signedIn(s);
      await _readItems(s, c, changed);
      st.error = null;
    } on JellyfinException catch (e) {
      st.error = 'Couldn\'t read the playlist: ${e.message}';
    } catch (e) {
      st.error = 'Couldn\'t read the playlist: ${'$e'.replaceAll(RegExp(r'\?[^\s)]*'), '')}';
    }
    st.status = null;
    await _save();
    if (!_disposed) notifyListeners();
  }

  /// Playlists… was closed: nothing listed is New any more.
  Future<void> markSeen(ServerEntry s) async {
    final st = _state[s.id];
    if (st == null) return;
    final all = {for (final p in st.all) p.id};
    if (st.seen != null && all.difference(st.seen!).isEmpty) return;
    st.seen = {...?st.seen, ...all};
    if (!_disposed) notifyListeners();
    await _save();
  }

  // ---- reading ----

  /// Reads [s]'s playlists with signed-in client [c]: the list, whether each is public, and the
  /// ticked ones' items. Called by ServerVideosModel's sync. Never throws: a problem shows in
  /// [statusFor].
  Future<void> read(ServerEntry s, JellyfinClient c) async {
    final st = _of(s.id);
    st.error = null;
    try {
      st.status = 'Reading playlists…';
      if (!_disposed) notifyListeners();
      final found = [for (final j in await c.playlists()) ?ServerPlaylist.fromJellyfin(j)];
      // Whether each is public: the new ones each time, all of them once a day (155 questions at
      // every sync made the read slow).
      final before = {for (final p in st.all) p.id: p.public};
      final everyOne = st.publicMs == null || now() - st.publicMs! > publicEvery.inMilliseconds;
      final ask = [for (final p in found) if (everyOne || !before.containsKey(p.id)) p];
      final public = {...before, ...await _publicOf(c, ask)};
      if (everyOne) st.publicMs = now();
      if (_disposed) return;
      st.all = [for (final p in found) p.withPublic(public[p.id])];
      final here = {for (final p in st.all) p.id};
      // The first read: everything there now counts as seen, so only later ones are New.
      st.seen = st.seen == null ? {...here} : st.seen!.intersection(here);
      // A playlist deleted, made private or no longer allowed: its tick and items go.
      st.chosen.removeWhere((id) => !here.contains(id));
      st.items.removeWhere((id, _) => !st.chosen.contains(id));
      await _readItems(s, c, st.chosen.toList());
      st.syncedMs = now();
    } on JellyfinException catch (e) {
      st.error = 'Couldn\'t read its playlists: ${e.message}';
    } catch (e) {
      st.error = 'Couldn\'t read its playlists: ${'$e'.replaceAll(RegExp(r'\?[^\s)]*'), '')}';
    }
    st.status = null;
    await _save();
    if (!_disposed) notifyListeners();
  }

  /// Whether each playlist is public, a few asked at once.
  Future<Map<String, bool?>> _publicOf(JellyfinClient c, List<ServerPlaylist> list) async {
    final out = <String, bool?>{};
    var next = 0;
    Future<void> worker() async {
      while (next < list.length && !_disposed) {
        final p = list[next++];
        out[p.id] = await c.playlistIsPublic(p.id);
      }
    }

    await Future.wait([for (var i = 0; i < min(askAtOnce, list.length); i++) worker()]);
    return out;
  }

  Future<void> _readItems(ServerEntry s, JellyfinClient c, List<String> ids) async {
    final st = _of(s.id);
    final names = {for (final p in st.all) p.id: p.name};
    var n = 0;
    for (final id in ids) {
      if (_disposed) return;
      st.status = ids.length == 1 ? 'Reading ${names[id] ?? 'the playlist'}…' : 'Reading playlists ${++n} / ${ids.length}';
      notifyListeners();
      final items = await c.playlistItems(id);
      st.items[id] = [
        for (final j in items)
          if (j['Id'] is String && _idOk(j['Id'] as String) && j['Type'] is String)
            ServerPlaylistItem(id: j['Id'] as String, type: j['Type'] as String, name: (j['Name'] as String?) ?? ''),
      ];
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

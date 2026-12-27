// Videos from Jellyfin servers (0.2.1): signs in, reads the server's video libraries into the
// Videos tab, plays from it and keeps where you got to the same on both sides.
//
// The user asked (25 Oct 2026) for HomeTunes to "actually support Jellyfin" for streaming; they
// chose videos now (music and audiobooks later) and progress synced both ways. Every Jellyfin
// server in Settings › Servers that's switched on for Videos is read:
//   - Signing in uses the user name and password saved for it (ServersModel keeps the password in
//     protected storage). The server's access token goes there too, under its own key, never into
//     a file or a backup; when the server stops accepting it, HomeTunes signs in again once.
//   - Its libraries of films, series and home videos become VideoItems (ids `jf:<server>:<item>`,
//     see remote_videos.dart): a series is a collection with its seasons and episodes, a film is
//     its own collection, as local ones are. Their pictures are downloaded into
//     <data>/art/server-video/<server>/ (so the tab works without the server, and the media
//     controls never get an address). What was read is kept in server_videos.json, so the tab
//     isn't empty when the server is off.
//   - Where you got to: the server's (its UserData) is used when it's newer than HomeTunes' own;
//     while playing, the server is told it started, where it's got to (every 10 s or on pause)
//     and that it stopped; marking watched / not watched is sent too. Anything that couldn't be
//     sent (the server was off) waits and is sent at the next sync.
// Libraries can be left out one by one (Settings › Servers › a server's ⋮ › Libraries…).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import '../models/video_segments.dart';
import '../services/jellyfin_client.dart';
import '../services/preview_sheets.dart' show PreviewSheets, ServicePreviewSheets;
import '../services/secret_store.dart';
import '../services/server_probe.dart' show candidateUrls;
import '../services/storage.dart';
import '../services/subsonic_client.dart' show isPlainHttpToInternet;
import '../services/subtitle_service_client.dart';
import 'collection_sharing.dart';
import 'video_groups.dart' show opensAsFilm, opensAsShow;
import 'remote_videos.dart';
import 'server_comics.dart';
import 'server_music.dart';
import 'jellyfin_code_sign_in.dart';
import 'jellyfin_read_cache.dart';
import 'server_playlists.dart';
import 'server_reader.dart';
import 'servers_model.dart';
import 'video_group_suggestions.dart' show ServerFilmSet;
import 'video_library_model.dart';
import 'video_types.dart' show videoType;

/// What HomeTunes remembers about one Jellyfin server (never its token or password).
class _ServerState {
  /// The address that worked (with its scheme), and the user it signed in as.
  String? base;
  String? userId;

  /// The libraries it has that hold videos, and the ones the user left out.
  List<JellyfinView> views = [];
  Set<String> hidden = {};

  /// Libraries already seen (Part 8): later ones are left out and New until ticked. Null until
  /// the first read.
  Set<String>? seen;

  /// When it last synced, and how many videos it gave.
  int? syncedMs;

  /// How long the last read of its videos took (Part 8), shown on the card.
  int? tookMs;
  int count = 0;

  /// What went wrong last time, or null.
  String? error;

  /// What's happening now ("Reading Films 40 / 200"), or null.
  String? status;

  /// The videos as last read (also given to VideoLibraryModel).
  List<VideoItem> videos = [];

  /// Backgrounds HomeTunes put on the server (23 Dec 2026): item → the picture's tag there.
  Map<String, String> sentBackdrops = {};

  /// Signed out by the user on this device (0.2.30): not read or signed in to again until they ask.
  bool signedOut = false;

  /// The server turned the sign-in down (0.2.35): it isn't tried again by itself, as each try
  /// counts towards the server locking the account. Sync now or a new sign-in clears it.
  JellyfinException? refused;

  /// Signed in with a code (0.2.35): there's no password to sign in again with, so when the
  /// sign-in ends a new code is needed.
  bool byCode = false;

  /// The items the server had as watched at the last read (0.2.30), to notice one that no longer is;
  /// null before the first read that kept them.
  Set<String>? watchedThere;

  /// Places and watched marks not sent yet, by item id: {positionMs, watched, updatedMs}.
  Map<String, Map<String, Object>> pending = {};

  Map<String, dynamic> toJson() => {
        if (base != null) 'base': base,
        if (userId != null) 'userId': userId,
        'views': [for (final v in views) v.toJson()],
        if (hidden.isNotEmpty) 'hidden': hidden.toList()..sort(),
        if (seen != null) 'seen': seen!.toList()..sort(),
        if (syncedMs != null) 'syncedMs': syncedMs,
        if (sentBackdrops.isNotEmpty) 'sentBackdrops': sentBackdrops,
        if (signedOut) 'signedOut': true,
        if (byCode) 'byCode': true,
        if (watchedThere != null) 'watchedThere': watchedThere!.toList()..sort(),
        'videos': [for (final v in videos) v.toJson()],
        // [pending] has its own small file since 0.2.12 (ServerVideosModel.pendingFileName).
      };

  static _ServerState fromJson(Object? j) {
    final s = _ServerState();
    if (j is! Map) return s;
    s.base = j['base'] as String?;
    s.userId = j['userId'] as String?;
    s.views = [for (final v in (j['views'] is List ? j['views'] as List : const [])) ?JellyfinView.fromJson(v)];
    s.hidden = {for (final h in (j['hidden'] is List ? j['hidden'] as List : const [])) if (h is String) h};
    s.seen = j['seen'] is List ? {for (final h in j['seen'] as List) if (h is String) h} : null;
    s.syncedMs = j['syncedMs'] as int?;
    s.signedOut = j['signedOut'] == true;
    s.byCode = j['byCode'] == true;
    s.watchedThere = j['watchedThere'] is List ? {for (final w in j['watchedThere'] as List) if (w is String) w} : null;
    if (j['sentBackdrops'] is Map) {
      s.sentBackdrops = {
        for (final e in (j['sentBackdrops'] as Map).entries)
          if (e.key is String && e.value is String) e.key as String: e.value as String,
      };
    }
    for (final v in (j['videos'] is List ? j['videos'] as List : const [])) {
      try {
        final item = VideoItem.fromJson(Map<String, dynamic>.from(v as Map));
        if (isRemoteVideoId(item.id)) s.videos.add(item);
      } catch (_) {}
    }
    s.count = s.videos.length;
    // Before 0.2.12 the places waiting to be sent were kept in this file.
    s.pending.addAll(pendingFromJson(j['pending']));
    return s;
  }

  /// Places waiting to be sent, from either file: {item: {positionMs, watched, updatedMs}}.
  static Map<String, Map<String, Object>> pendingFromJson(Object? pend) => {
        if (pend is Map)
          for (final e in pend.entries)
            if (e.key is String && e.value is Map)
              e.key as String: {
                for (final x in (e.value as Map).entries)
                  if (x.key is String && (x.value is int || x.value is bool)) x.key as String: x.value as Object,
              },
      };
}

class ServerVideosModel extends ChangeNotifier implements RemoteVideoSource, ServerReader, JellyfinHost {
  ServerVideosModel({
    required this.storage,
    required this.servers,
    required this.videos,
    SecretStore? secrets,
    this.appVersion = '0',
    http.Client Function()? httpClient,
    String? deviceName,
    Storage? shared,
  })  : secrets = secrets ?? servers.secrets,
        shared = shared ?? storage,
        _makeHttp = httpClient,
        deviceName = deviceName ?? _thisDevice() {
    _known = {for (final s in servers.all) s.id: s};
    servers.addListener(_onServers);
    servers.signInChecks[ServerType.jellyfin] = _signInProblem;
    videos.remote = this;
    videos.serverFilmSets = boxSets;
    videos.onGroupsChanged = _groupsChanged;
    videos.serverPreviewSheets = previewSheetsFor;
  }

  /// A server video's timeline preview sheets, from the PC service beside its Jellyfin server
  /// (10 Dec 2026). Whether it has any is only known by asking.
  PreviewSheets? previewSheetsFor(VideoItem v) {
    final service = subtitleServiceFor(v);
    final item = remoteItemOf(v.id);
    return service == null || item == null ? null : ServicePreviewSheets(service.base, item);
  }

  // ---- sharing film collections (9 Nov 2026; docs/ai-context/09_COLLECTION_SHARING_PLAN.md) ----

  /// How long after a change to the collections they're shared (several quick changes go as one).
  static Duration shareDelay = const Duration(seconds: 4);
  Timer? _shareTimer;
  final Map<String, Future<void>> _shareJobs = {};

  void _groupsChanged() {
    if (_disposed || !videos.shareGroups) return;
    _shareTimer?.cancel();
    _shareTimer = Timer(shareDelay, () {
      for (final s in videoServers) {
        if (_state[s.id]?.syncedMs != null) unawaited(shareGroupsWith(s));
      }
    });
  }

  /// Shares the film collections with [s]: one at a time per server. Never throws; how it went
  /// is in [VideoLibraryModel.sharing].
  Future<void> shareGroupsWith(ServerEntry s, {JellyfinClient? client}) {
    final running = _shareJobs[s.id];
    final job = (running ?? Future<void>.value()).then((_) => _share(s, client));
    _shareJobs[s.id] = job;
    job.whenComplete(() {
      if (identical(_shareJobs[s.id], job)) _shareJobs.remove(s.id);
    });
    return job;
  }

  Future<void> _share(ServerEntry s, JellyfinClient? client) async {
    if (_disposed || !videos.shareGroups) return;
    final generation = _generation;
    try {
      final c = client ?? await _signedIn(s);
      final out = await shareCollections(
        serverKey: s.id,
        serverName: s.name,
        userName: s.username,
        server: JellyfinCollectionServer(c),
        groups: videos.groups,
        filmsByItem: videos.serverFilms(s.id),
        find: videos.collectionByKey,
      );
      if (generation != _generation || _disposed) return;
      videos.setSharing(s.id, (server: s.name, shared: out.shared, problem: out.problem));
    } catch (_) {
      if (generation != _generation || _disposed) return;
      videos.setSharing(s.id, (
        server: s.name,
        shared: videos.sharing[s.id]?.shared ?? 0,
        problem: 'Couldn\'t reach ${s.name} to share collections just now. HomeTunes tries again with the next read.',
      ));
    }
  }

  /// Where the catalogue is kept: the profile's folder with profiles on (phase 3, [useStorage]).
  Storage storage;
  final ServersModel servers;
  final VideoLibraryModel videos;

  /// Goes up when someone else is picked: a read that was under way for the person before
  /// doesn't land in the new person's videos.
  int _generation = 0;

  // ---- downloads are everyone's (the user, 8 Nov: "If content is downloaded onto the device it
  // should be accessible to all profiles") ----

  /// The data folder (with profiles off, the same as [storage]): [offlineFileName] is kept there.
  final Storage shared;

  /// The details of every server video downloaded on this device, by server, so each profile
  /// sees them even without its own sign-in to that server (or when the server is someone
  /// else's). {server: [video, …]}.
  static const offlineFileName = 'downloaded_videos.json';

  /// Whether a video is downloaded on this device (DownloadsModel; main.dart sets it).
  bool Function(String id)? isDownloaded;

  Map<String, List<VideoItem>> _offline = {};
  Timer? _offlineTimer;

  /// [list] (a server's videos as this person's sign-in read them) and the downloaded ones from
  /// that server it doesn't have.
  List<VideoItem> _withDownloaded(String server, List<VideoItem> list) {
    final extra = _offline[server];
    if (extra == null || extra.isEmpty) return list;
    final have = {for (final v in list) v.id};
    return [...list, for (final v in extra) if (!have.contains(v.id)) v];
  }

  Future<void> _loadOffline() async {
    final j = await shared.read(offlineFileName);
    final out = <String, List<VideoItem>>{};
    if (j is Map) {
      for (final e in j.entries) {
        if (e.key is! String || e.value is! List) continue;
        final list = <VideoItem>[];
        for (final v in e.value as List) {
          try {
            final item = VideoItem.fromJson(Map<String, dynamic>.from(v as Map));
            if (isRemoteVideoId(item.id)) list.add(item);
          } catch (_) {}
        }
        if (list.isNotEmpty) out[e.key as String] = list;
      }
    }
    _offline = out;
  }

  /// The downloads changed (or a server was read): the list of downloaded videos is brought up
  /// to date a moment later (downloads tell their progress many times a second).
  void downloadsChanged() {
    _offlineTimer?.cancel();
    _offlineTimer = Timer(const Duration(seconds: 2), () => unawaited(rememberDownloaded()));
  }

  /// Brings [offlineFileName] up to date: the downloaded videos this person's servers know of, and
  /// the ones already remembered that are still downloaded.
  @visibleForTesting
  Future<void> rememberDownloaded() async {
    final done = isDownloaded;
    if (done == null || _disposed) return;
    final next = <String, List<VideoItem>>{};
    final seen = <String>{};
    void add(String server, VideoItem v) {
      if (!done(v.id) || !seen.add(v.id)) return;
      (next[server] ??= []).add(v);
    }

    for (final e in _state.entries) {
      for (final v in e.value.videos) {
        add(e.key, v);
      }
    }
    for (final e in _offline.entries) {
      for (final v in e.value) {
        add(e.key, v);
      }
    }
    String ids(Map<String, List<VideoItem>> m) =>
        ([for (final e in m.entries) for (final v in e.value) '${e.key}/${v.id}']..sort()).join(',');
    if (ids(next) == ids(_offline)) return;
    _offline = next;
    await shared.write(offlineFileName, {
      for (final e in next.entries) e.key: [for (final v in e.value) v.toJson()],
    });
  }

  /// Takes the servers as they are now as already known, so a profile switch (another user name
  /// on the same server) isn't taken for an edit that signs the last person out (phase 3).
  void knowServers() => _known = {for (final s in servers.all) s.id: s};

  /// Someone else is watching (Profiles, phase 3): what the last person had from the servers
  /// leaves the Videos tab, and this person's own catalogue (read with their own sign-in) is used.
  /// A profile that hasn't signed in to a server sees nothing from it (the user's answer, 8 Nov).
  Future<void> useStorage(Storage s) async {
    knowServers();
    _generation++;
    // What the last person downloaded stays everyone's.
    _offlineTimer?.cancel();
    await rememberDownloaded();
    if (_state.values.any((st) => st.pending.isNotEmpty)) await _savePending();
    for (final c in _clients.values) {
      c.close();
    }
    _clients.clear();
    _codes.clear();
    _syncing.clear();
    for (final id in {..._state.keys, ..._offline.keys}) {
      videos.removeServerVideos(id);
    }
    _state.clear();
    _problems.clear();
    _sessions.clear();
    _lastProgress.clear();
    deviceId = '';
    storage = s;
    readCache.useStorage(s);
    await load();
    _lastRead = now();
    unawaited(syncAll());
  }
  final SecretStore? secrets;
  final String appVersion;
  final String deviceName;
  final http.Client Function()? _makeHttp;

  static const fileName = 'server_videos.json';

  /// Places and watched marks waiting to be sent to a server (0.2.12): {server: {item: …}}. They
  /// used to be in [fileName], so a place that couldn't be sent mid-film (a Wi-Fi blip) wrote
  /// the whole catalogue, twice (when it failed, and when it went at last): 7.4 MB, about a
  /// second's freeze each on the test TV. Now a few bytes.
  static const pendingFileName = 'server_videos_pending.json';

  /// The types of item read as videos.
  /// Music videos too since Part 8 (a Music Videos library can be ticked in Libraries…).
  static const videoTypes = ['Movie', 'Episode', 'Video', 'MusicVideo'];

  /// How often the servers are read again while HomeTunes is open.
  static const resyncEvery = Duration(minutes: 30);

  /// Where it's got to is sent at most this often while playing (and on every pause).
  static const progressEvery = Duration(seconds: 10);

  /// The picture sizes asked for: a video's own (wide) and a collection's poster.
  static const thumbWidth = 640, posterWidth = 500, personWidth = 200, backdropWidth = 1280;

  static String _thisDevice() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') return host;
    } catch (_) {}
    return Platform.isAndroid ? 'Android' : Platform.operatingSystem;
  }

  /// This install's id for the servers (made once, kept in server_videos.json).
  String deviceId = '';

  final Map<String, _ServerState> _state = {};
  final Map<String, JellyfinClient> _clients = {};
  final Map<String, Future<void>> _syncing = {};
  Map<String, ServerEntry> _known = {};
  Timer? _resync;
  bool _disposed = false;

  /// For tests: the clock.
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  // ---- which servers ----

  static bool _isVideoServer(ServerEntry s) => s.type == ServerType.jellyfin && s.uses.contains(MediaKind.videos);

  /// The Jellyfin servers switched on for videos.
  List<ServerEntry> get videoServers => [for (final s in servers.all) if (_isVideoServer(s)) s];

  // ---- music (Part 5, 12 Dec 2026) ----

  /// Reads the music of the servers switched on for Music, in the same sync (main.dart sets it).
  JellyfinMusic? music;

  /// Reads the manga and comics of the servers switched on for them, in the same sync (24 Dec 2026;
  /// main.dart sets it).
  JellyfinComics? comics;

  /// Reads the playlists the account may see and the ticked ones' items (Part 8; main.dart sets it).
  JellyfinPlaylists? playlists;

  /// What the servers gave last time, so a sync asks only for what changed (Part 8).
  late final JellyfinReadCache readCache = JellyfinReadCache(storage)..now = () => now();

  @override
  Future<List<Map<String, dynamic>>> cachedItems(
    ServerEntry s,
    JellyfinClient c, {
    required String key,
    required String parentId,
    required List<String> types,
    required List<String> fields,
    JellyfinProgress? onProgress,
  }) =>
      readCache.items(c, serverId: s.id, key: key, parentId: parentId, types: types, fields: fields, onProgress: onProgress);

  /// Read at all: switched on for videos, for music, or for manga and comics.
  bool _readsServer(ServerEntry s) =>
      _isVideoServer(s) ||
      (music != null && JellyfinMusic.readsMusic(s)) ||
      (comics != null && JellyfinComics.readsComics(s));

  /// The Jellyfin servers read (for anything).
  List<ServerEntry> get readServers => [for (final s in servers.all) if (_readsServer(s)) s];

  @override
  Future<JellyfinClient> signedIn(ServerEntry s) => _signedIn(s);

  @override
  JellyfinClient? clientNow(String serverId) {
    final c = _clients[serverId];
    return c != null && c.token != null ? c : null;
  }

  _ServerState _of(String id) => _state[id] ??= _ServerState();

  /// The key the server's token is kept under in protected storage.
  static String tokenKey(ServerEntry s) => _tokenKeyFor(s.url, s.username);
  static String _tokenKeyFor(String url, String username) => 'jellyfin-token:${username.trim()}@${url.trim().toLowerCase()}';

  // ---- status, for Settings › Servers ----

  /// Whether this server is being read now.
  @override
  bool isSyncing(ServerEntry s) => _syncing.containsKey(s.id);

  /// A line about how the server is doing ("Signed in · 245 videos · read 5 min ago").
  @override
  String statusFor(ServerEntry s) {
    final st = _state[s.id];
    if (!s.uses.contains(MediaKind.videos)) return 'Switch it on to show its videos in the Videos tab.';
    if (st == null) return 'Not read yet.';
    if (st.status != null) return st.status!;
    if (st.error != null) return st.error!;
    if (st.syncedMs == null) return 'Not read yet.';
    final hidden = st.hidden.isEmpty ? '' : ' · ${st.hidden.length} ${st.hidden.length == 1 ? 'library' : 'libraries'} left out';
    final took = st.tookMs == null ? '' : ' in ${tookText(st.tookMs!)}';
    return 'Signed in as ${s.username} · ${st.count} ${st.count == 1 ? 'video' : 'videos'}$hidden · read ${_ago(st.syncedMs!)}$took';
  }

  /// Green (fine), red (a problem) or no dot.
  @override
  bool? okFor(ServerEntry s) {
    final st = _state[s.id];
    if (st == null || st.status != null || !s.uses.contains(MediaKind.videos)) return null;
    if (st.error != null) return false;
    return st.syncedMs == null ? null : true;
  }

  String _ago(int ms) {
    final d = Duration(milliseconds: max(0, now() - ms));
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} ${d.inDays == 1 ? 'day' : 'days'} ago';
  }

  // ---- ServerReader (Settings › Servers, 0.2.7) ----

  @override
  MediaKind get readsKind => MediaKind.videos;

  @override
  bool reads(ServerEntry s) => _isVideoServer(s);

  @override
  List<ServerLibraryChoice> libraryChoicesOf(ServerEntry s) => [for (final v in librariesOf(s)) (id: v.id, name: v.name)];

  /// The server's video libraries (as last read).
  List<JellyfinView> librariesOf(ServerEntry s) => List.unmodifiable(_state[s.id]?.views ?? const <JellyfinView>[]);

  @override
  bool isLibraryShown(ServerEntry s, String viewId) => !(_state[s.id]?.hidden.contains(viewId) ?? false);

  /// Shows or leaves out one of the server's libraries; the server is read again.
  @override
  Future<void> setLibraryShown(ServerEntry s, String viewId, bool shown) => setLibrariesShown(s, [viewId], shown);

  /// Shows or leaves out several libraries at once (Libraries…' Tick all), then reads the server
  /// once. A library ticked or unticked is no longer New.
  Future<void> setLibrariesShown(ServerEntry s, Iterable<String> ids, bool shown) async {
    final st = _of(s.id);
    var changed = false;
    for (final id in ids) {
      changed = (shown ? st.hidden.remove(id) : st.hidden.add(id)) || changed;
      st.seen?.add(id);
    }
    notifyListeners();
    await _save();
    if (changed) await sync(s);
  }

  /// Whether library [viewId] turned up since Libraries… was last looked at (Part 8).
  bool isLibraryNew(ServerEntry s, String viewId) {
    final seen = _state[s.id]?.seen;
    return seen != null && !seen.contains(viewId);
  }

  /// Libraries… was closed: none of its video libraries is New any more (they stay left out
  /// until ticked).
  Future<void> markLibrariesSeen(ServerEntry s) async {
    final st = _state[s.id];
    if (st == null || st.seen == null) return;
    final all = {for (final v in st.views) v.id};
    if (all.difference(st.seen!).isEmpty) return;
    st.seen!.addAll(all);
    notifyListeners();
    await _save();
  }

  // ---- loading and saving ----

  Future<void> load() async {
    final j = await storage.read(fileName);
    if (j is Map) {
      deviceId = j['deviceId'] is String ? j['deviceId'] as String : '';
      _sendBackgrounds = j['sendBackgrounds'] != false;
      final list = j['servers'];
      if (list is Map) {
        for (final e in list.entries) {
          if (e.key is String) _state[e.key as String] = _ServerState.fromJson(e.value);
        }
      }
    }
    // Places waiting to be sent (their own file since 0.2.12). Ones still in the old place, in
    // the catalogue, were read with it above: they move to the small file, once.
    final hadOld = _state.values.any((st) => st.pending.isNotEmpty);
    final pend = await storage.read(pendingFileName);
    if (pend is Map) {
      for (final e in pend.entries) {
        if (e.key is String) _of(e.key as String).pending.addAll(_ServerState.pendingFromJson(e.value));
      }
    }
    if (deviceId.isEmpty) {
      deviceId = _newDeviceId();
      await _save();
    } else if (hadOld) {
      await _savePending();
      await _save();
    }
    // Servers that went while HomeTunes was closed are forgotten; the rest show at once.
    _state.removeWhere((id, _) => servers.byId(id)?.type != ServerType.jellyfin);
    // With the videos downloaded on this device, whoever's sign-in found them (8 Nov).
    await _loadOffline();
    final shown = {for (final s in videoServers) s.id};
    for (final id in {...shown, ..._offline.keys}) {
      // A server not switched on for videos here shows just its downloaded videos.
      final list = _withDownloaded(id, shown.contains(id) ? (_state[id]?.videos ?? const []) : const []);
      if (list.isNotEmpty) videos.setServerVideos(id, list);
    }
    _known = {for (final s in servers.all) s.id: s};
    notifyListeners();
  }

  static String _newDeviceId() {
    final r = Random.secure();
    return 'hometunes-${List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  // ---- for someone not using HomeTunes now (setting up from another device, 0.2.36) ----

  /// The device id kept with [personal]'s catalogue (their profile's folder), made if there isn't one.
  static Future<String> deviceIdIn(Storage personal) async {
    final j = await personal.read(fileName);
    if (j is Map && j['deviceId'] is String && (j['deviceId'] as String).isNotEmpty) return j['deviceId'] as String;
    final id = _newDeviceId();
    await personal.write(fileName, {if (j is Map) ...j, 'deviceId': id});
    return id;
  }

  /// Keeps a sign-in by code for their server [id] at [url], used when they next open HomeTunes.
  static Future<void> putSignIn(Storage personal, SecretStore? secrets,
      {required String id, required String url, required JellyfinCodeResult result}) async {
    final j = await personal.read(fileName);
    final all = j is Map && j['servers'] is Map ? j['servers'] as Map : const {};
    final old = all[id] is Map ? {...all[id] as Map} : <Object?, Object?>{};
    old.remove('signedOut');
    await secrets?.write(_tokenKeyFor(url, result.username), result.signIn.token);
    await personal.write(fileName, {
      if (j is Map) ...j,
      'servers': {...all, id: {...old, 'base': result.base, 'userId': result.signIn.userId, 'byCode': true}},
    });
  }

  /// [approveCode] for someone else on this device ([personal]: their profile's folder), with
  /// their own saved sign-in to [s].
  Future<String?> approveCodeAs(Storage personal, ServerEntry s, String code) async {
    final token = await secrets?.read(tokenKey(s));
    const ended = 'This device\'s sign-in for them has ended. Switch to their profile, sign in, and try again.';
    if (token == null) return ended;
    final id = await deviceIdIn(personal);
    String? why;
    for (final base in candidateUrls(s.url)) {
      if (isPlainHttpToInternet(base)) continue;
      final c = newClient(base, token: token, deviceId: id);
      try {
        await c.approveQuickConnect(code);
        return null;
      } on JellyfinException catch (e) {
        why = e.signedOut ? ended : e.message;
        if (e.fromServer) break;
      } finally {
        c.close();
      }
    }
    return why ?? 'HomeTunes won\'t do this over plain http to an address on the internet.';
  }

  Future<void> _save() => storage.write(fileName, {
        'deviceId': deviceId,
        if (!_sendBackgrounds) 'sendBackgrounds': false,
        'servers': {for (final e in _state.entries) e.key: e.value.toJson()},
      });

  /// Saves just the places waiting to be sent (a few bytes; 0.2.12).
  Future<void> _savePending() => storage.write(pendingFileName, {
        for (final e in _state.entries)
          if (e.value.pending.isNotEmpty) e.key: e.value.pending,
      });

  /// While this says yes (a video is playing; main.dart sets it), the half-hourly re-read waits
  /// (0.2.12). The user agreed (8 Nov 2026) that new things on the server show once the video is
  /// paused or stopped. A re-read that does find something rebuilds the Videos tab, which can
  /// hold the picture for a moment on a TV.
  bool Function()? holdResync;

  /// How often the clock is looked at for the next re-read (so one held by a video goes soon
  /// after it stops).
  static Duration resyncCheckEvery = const Duration(minutes: 1);

  int _lastRead = 0;

  /// Reads every video server now, then again every [resyncEvery] while HomeTunes is open. When
  /// every one was read less than [resyncEvery] ago (14 Nov 2026: a TV closes HomeTunes in the
  /// background often, and each opening read some 6,000 videos again), the first read waits
  /// until it's due; what was read last time shows meanwhile.
  void start() {
    final reads = [for (final s in readServers) _state[s.id]?.syncedMs];
    final oldest = reads.isEmpty || reads.contains(null) ? null : reads.whereType<int>().reduce(min);
    final every = syncEvery() ?? resyncEvery;
    if (oldest != null && now() - oldest >= 0 && now() - oldest < every.inMilliseconds) {
      _lastRead = oldest;
    } else if (!readOnOpen()) {
      // Settings › Servers › Read when HomeTunes opens is off: the next read is a whole wait away.
      _lastRead = now();
    } else if (holdResync?.call() ?? false) {
      // Not allowed now (Wi-Fi only, on mobile data): read as soon as it is.
      _lastRead = 0;
    } else {
      _lastRead = now();
      unawaited(syncAll());
    }
    _resync?.cancel();
    _resync = Timer.periodic(resyncCheckEvery, (_) => resyncIfDue());
  }

  /// Settings › Servers › When to read the servers (0.2.18; main.dart sets these): how long between
  /// reads (null: only Sync now), and whether to read when HomeTunes opens.
  Duration? Function() syncEvery = () => resyncEvery;
  bool Function() readOnOpen = () => true;

  /// The re-read, when it's due and nothing holds it (a video playing, Wi-Fi only on mobile data).
  @visibleForTesting
  void resyncIfDue() {
    final every = syncEvery();
    if (every == null) return;
    if (now() - _lastRead < every.inMilliseconds) return;
    if (holdResync?.call() ?? false) return;
    _lastRead = now();
    unawaited(syncAll());
  }

  /// Reads every Jellyfin server that's switched on for videos.
  /// (Not one the user signed out of, 0.2.30: it was signed in to again within the half hour.)
  Future<void> syncAll() => Future.wait([for (final s in readServers) if (!_of(s.id).signedOut && _of(s.id).refused == null) sync(s)]);

  // ---- following Settings › Servers ----

  void _onServers() {
    final now = {for (final s in servers.all) s.id: s};
    for (final old in _known.values) {
      if (old.type != ServerType.jellyfin) continue;
      final cur = now[old.id];
      if (cur == null || cur.type != ServerType.jellyfin) {
        // Removed: its videos, places, pictures and sign-in go.
        unawaited(_forget(old, removed: true));
        continue;
      }
      final moved = cur.url.trim().toLowerCase() != old.url.trim().toLowerCase() || cur.username.trim() != old.username.trim();
      if (moved) {
        // Another address or user: sign in again.
        _clients.remove(cur.id)?.close();
        unawaited(secrets?.delete(tokenKey(old)));
        final st = _of(cur.id);
        st.base = null;
        st.userId = null;
        st.refused = null;
        st.byCode = false;
        // Another account may see other things: nothing kept from the last one is used (Part 8).
        unawaited(readCache.forget(cur.id));
        if (_readsServer(cur)) unawaited(sync(cur));
      } else {
        final musicOn = JellyfinMusic.readsMusic(cur), musicWas = JellyfinMusic.readsMusic(old);
        final comicsOn = JellyfinComics.readsComics(cur), comicsWas = JellyfinComics.readsComics(old);
        if ((_isVideoServer(cur) && !_isVideoServer(old)) || (musicOn && !musicWas) || (comicsOn && !comicsWas)) {
          unawaited(sync(cur));
        }
        if (!_isVideoServer(cur) && _isVideoServer(old)) {
          // Switched off for videos: they leave the Videos tab (their places stay, for switching back).
          videos.removeServerVideos(cur.id);
          notifyListeners();
        }
        // Switched off for music: its songs leave the library (Part 5).
        if (!musicOn && musicWas) unawaited(music?.forget(cur.id));
        // Switched off for manga and comics: they leave the Digital Books tab.
        if (!comicsOn && comicsWas) unawaited(comics?.forget(cur.id));
      }
    }
    for (final cur in now.values) {
      if (!_known.containsKey(cur.id) && _readsServer(cur)) unawaited(sync(cur));
    }
    _known = now;
  }

  /// Signs out of [s] on this device: its token is forgotten, and it's left alone until Sync now
  /// signs in again with the saved password. Its videos stay.
  @override
  Future<void> signOut(ServerEntry s) async {
    final c = _clients.remove(s.id);
    await c?.signOut();
    c?.close();
    await secrets?.delete(tokenKey(s));
    final st = _of(s.id);
    st.userId = null;
    st.signedOut = true;
    st.error = _signedOutText(st);
    notifyListeners();
    await _save();
  }

  static String _signedOutText(_ServerState st) =>
      st.byCode ? 'Signed out. Use Sign in with a code… to sign in again.' : 'Signed out. Use Sync now to sign in again.';

  Future<void> _forget(ServerEntry s, {bool removed = false}) async {
    final c = _clients.remove(s.id);
    if (removed) await c?.signOut();
    c?.close();
    await secrets?.delete(tokenKey(s));
    _state.remove(s.id);
    videos.removeServerVideos(s.id, forget: removed);
    await music?.forget(s.id, removed: removed);
    await comics?.forget(s.id, removed: removed);
    if (removed) await readCache.forget(s.id);
    if (removed) await playlists?.forget(s.id);
    try {
      final dir = Directory(_pictureDir(s.id));
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    if (_disposed) return; // closed down meanwhile: don't save either
    notifyListeners();
    await _save();
    await _savePending();
  }

  // ---- signing in with a code (Quick Connect, 0.2.35; docs: 28_FASTER_SIGN_IN_PLAN) ----

  /// Sign-ins that came by code for servers not in the list yet (or not as that user), by token key.
  final Map<String, JellyfinCodeResult> _codes = {};

  /// Asks the server at [url] for a code for this device. Uses this install's own device id, as
  /// the sign-in it gives belongs to that device.
  JellyfinCodeSignIn codeSignIn(String url) => JellyfinCodeSignIn(urls: candidateUrls(url), makeClient: _newClient);

  /// Keeps [r] ready for the server at [url]. Called before the server is added or changed in
  /// Settings › Servers, since that reads it at once; [finishCode] follows.
  void holdCode(String url, JellyfinCodeResult r) => _codes[_tokenKeyFor(url, r.username)] = r;

  /// [s] was added or changed for a sign-in by code: uses it, and reads the server.
  Future<void> finishCode(ServerEntry s) async {
    // A read with the old sign-in finishes first.
    if (_codes.containsKey(tokenKey(s))) await _syncing[s.id];
    await _useCode(s);
    if (_disposed || servers.byId(s.id) == null || !_readsServer(s)) return;
    await sync(s);
  }

  /// Takes up the sign-in held for [s], if there is one.
  Future<JellyfinClient?> _useCode(ServerEntry s) async {
    final r = _codes.remove(tokenKey(s));
    if (r == null) return null;
    final st = _of(s.id);
    _clients.remove(s.id)?.close();
    st
      ..base = r.base
      ..userId = r.signIn.userId
      ..byCode = true
      ..signedOut = false
      ..refused = null
      ..error = null;
    final c = _clients[s.id] = _newClient(r.base, token: r.signIn.token, userId: r.signIn.userId);
    await secrets?.write(tokenKey(s), r.signIn.token);
    await _save();
    return c;
  }

  /// Test connection with the sign-in this device has: null when it works, else why not.
  Future<String?> _signInProblem(ServerEntry s) async {
    try {
      await (await _signedIn(s)).views();
      return null;
    } on JellyfinException catch (e) {
      return e.message;
    }
  }

  /// The password was typed again for [s] after the server had turned it down: tries it now.
  void passwordChanged(ServerEntry s) {
    if (_state[s.id]?.refused != null && _readsServer(s)) unawaited(sync(s));
  }

  /// Approve a device…: signs in the device showing [code] as this user. Null when it worked,
  /// else why not.
  Future<String?> approveCode(ServerEntry s, String code) async {
    final digits = code.replaceAll(RegExp(r'[\s-]'), '');
    if (!RegExp(r'^\d{6}$').hasMatch(digits)) return 'Type the 6 digits the other device shows.';
    try {
      final c = await _signedIn(s);
      if (isPlainHttpToInternet(c.baseUrl)) return 'HomeTunes won\'t do this over plain http to an address on the internet.';
      await c.approveQuickConnect(digits);
      return null;
    } on JellyfinException catch (e) {
      return e.signedOut ? 'This device isn\'t signed in to ${s.name} itself. Sign in here first.' : e.message;
    }
  }

  // ---- signing in ----

  http.Client? _http() => _makeHttp?.call();

  JellyfinClient _newClient(String base, {String? token, String? userId}) => newClient(base, token: token, userId: userId);

  /// A client for [base]; [deviceId] for someone else's profile (null: the one in use).
  JellyfinClient newClient(String base, {String? token, String? userId, String? deviceId}) => JellyfinClient(
        baseUrl: base,
        deviceId: deviceId ?? this.deviceId,
        deviceName: deviceName,
        appVersion: appVersion,
        token: token,
        userId: userId,
        httpClient: _http(),
      );

  /// A client signed in to [s]: the saved token if there is one, else a new sign-in with the
  /// saved password. Throws [JellyfinException] with a sentence for the user.
  Future<JellyfinClient> _signedIn(ServerEntry s, {bool fresh = false}) async {
    final byCode = await _useCode(s);
    if (byCode != null) return byCode;
    final st = _of(s.id);
    if (st.signedOut) throw JellyfinException(_signedOutText(st));
    if (st.refused case final no?) throw no;
    if (!fresh) {
      final c = _clients[s.id];
      if (c != null && c.token != null) return c;
      final token = await secrets?.read(tokenKey(s));
      if (token != null && st.base != null && st.userId != null) {
        return _clients[s.id] = _newClient(st.base!, token: token, userId: st.userId);
      }
    }
    _clients.remove(s.id)?.close();
    if (s.username.trim().isEmpty) {
      throw const JellyfinException('Add the user name and password for this server with Edit… to sign in.');
    }
    final password = await servers.passwordOf(s);
    // A code gave the last sign-in and it has ended: a blank password would only be turned down.
    if (password.isEmpty && st.byCode) {
      throw st.refused = const JellyfinException(
          'This device\'s sign-in has ended. Use Sign in with a code… (or Edit… for a password) to sign in again.',
          fromServer: true, status: 401);
    }
    JellyfinException? last;
    for (final base in candidateUrls(s.url)) {
      // The password never goes over plain http to an address on the internet.
      if (base.startsWith('http://') && isPlainHttpToInternet(base)) {
        last ??= const JellyfinException(
          'HomeTunes won\'t send your password over plain http to an address on the internet. '
          'Use https, or connect over your home network or Tailscale.',
        );
        continue;
      }
      final c = _newClient(base);
      try {
        final r = await c.signIn(s.username.trim(), password);
        // Someone else was picked meanwhile (Profiles, phase 3): the token is kept for its user,
        // but this client isn't handed to the next person.
        if (servers.byId(s.id)?.username.trim() != s.username.trim()) {
          await secrets?.write(tokenKey(s), r.token);
          return c;
        }
        st.base = base;
        st.userId = r.userId;
        st.byCode = false;
        await secrets?.write(tokenKey(s), r.token);
        await _save();
        return _clients[s.id] = c;
      } on JellyfinException catch (e) {
        c.close();
        last = e;
        if (e.status == 401 || e.status == 403) st.refused = e;
        if (e.fromServer) break; // a real answer (wrong password): no point trying http as well
      }
    }
    throw last ?? const JellyfinException('Couldn\'t reach the server.');
  }

  // ---- reading the server ----

  /// Reads [s]'s video libraries into the Videos tab (once at a time; a second call waits for
  /// the first).
  @override
  Future<void> sync(ServerEntry s) {
    final running = _syncing[s.id];
    if (running != null) return running;
    final job = _sync(s);
    _syncing[s.id] = job;
    job.whenComplete(() {
      if (identical(_syncing[s.id], job)) _syncing.remove(s.id);
      if (!_disposed) notifyListeners();
    });
    return job;
  }

  Future<void> _sync(ServerEntry s) async {
    final generation = _generation;
    final st = _of(s.id);
    st.signedOut = false; // asked for
    st.refused = null;
    st.error = null;
    st.status = 'Signing in…';
    notifyListeners();
    final watch = Stopwatch()..start();
    // Its music, read at the same time as its videos (Part 8; one after the other before).
    Future<void>? musicJob;
    // And its manga and comics.
    Future<void>? comicsJob;
    // Starts both. The first time, once the videos are in (0.2.35): a server busy with music took
    // too long over the films, and a new device showed nothing.
    void Function()? startOthers;
    try {
      JellyfinClient c;
      List<JellyfinView> views;
      // (Outside the try, 0.2.35: a password just turned down was sent straight away again.)
      c = await _signedIn(s);
      try {
        views = await c.views();
      } on JellyfinException catch (e) {
        if (!e.signedOut) rethrow;
        // The token stopped working (signed out on the server): sign in again, once.
        await secrets?.delete(tokenKey(s));
        c = await _signedIn(s, fresh: true);
        views = await c.views();
      }
      await _sendPending(s, c);
      final m = music;
      final forMusic = servers.byId(s.id) ?? s;
      final mc = comics;
      startOthers = () {
        startOthers = null;
        if (m != null && JellyfinMusic.readsMusic(forMusic) && generation == _generation) musicJob = m.read(forMusic, c, views);
        if (mc != null && JellyfinComics.readsComics(forMusic) && generation == _generation) comicsJob = mc.read(forMusic, c, views);
      };
      if (st.syncedMs != null || !_isVideoServer(forMusic)) startOthers?.call();
      final oldViews = jsonEncode(st.views);
      st.views = [for (final v in views) if (v.holdsVideos) v];
      // A library made after the first read waits until it's ticked (Part 8).
      st.seen = noteNewLibraries(st.seen, [for (final v in st.views) v.id], st.hidden);
      final viewsChanged = jsonEncode(st.views) != oldViews;
      // Only read for videos when it's switched on for them (it may be read for music only).
      final shown = [for (final v in st.views) if (!st.hidden.contains(v.id) && _isVideoServer(servers.byId(s.id) ?? s)) v];
      // The pictures already here, listed once in the background (0.2.12; see videoFromJellyfin).
      final existing = await _picturesHere(s.id);
      final found = <VideoItem>[];
      final places = <String, VideoPlace>{};
      final watched = <String>{}, notWatched = <String>{};
      final pictures = <ServerPicture>[];
      for (final view in shown) {
        st.status = 'Reading ${view.name}…';
        notifyListeners();
        final series = <String, Map<String, dynamic>>{};
        if (view.collectionType != 'movies' && view.collectionType != 'homevideos') {
          for (final x in await cachedItems(
            s,
            c,
            key: '${view.id}-shows',
            parentId: view.id,
            // Seasons too (10 Dec 2026, media redesign Part 6): their posters for the show's page.
            types: const ['Series', 'Season'],
            // Ratings and extra details too (Part 7, 10 Dec 2026).
            fields: const ['Overview', 'Genres', 'ProductionYear', ...JellyfinClient.detailFields, 'People'],
          )) {
            if (x['Id'] is String) series[x['Id'] as String] = x;
          }
        }
        final items = await cachedItems(
          s,
          c,
          key: '${view.id}-videos',
          parentId: view.id,
          types: videoTypes,
          // Ratings and extra details (Part 7); the cast for films only (every episode's guest
          // stars would make the read much bigger).
          fields: [
            ...JellyfinClient.videoFields,
            ...JellyfinClient.detailFields,
            if (view.collectionType == 'movies') 'People',
          ],
          onProgress: (done, total) {
            st.status = 'Reading ${view.name} $done / $total';
            notifyListeners();
          },
        );
        var n = 0;
        for (final j in items) {
          // A couple of hundred at a time, letting the screen draw and the remote work in between
          // (0.2.12: the ~5,900 in one go held the test TV for about a second).
          if (++n % 200 == 0) await Future<void>.delayed(Duration.zero);
          final made = videoFromJellyfin(j, serverKey: s.id, view: view, series: series, pictureDir: _pictureDir(s.id), existing: existing);
          if (made == null) continue;
          found.add(made.video);
          pictures.addAll(made.pictures);
          final place = placeFromJellyfin(j['UserData']);
          if (place != null) places[made.video.id] = place;
          final item = remoteItemOf(made.video.id);
          if (item != null && j['UserData'] is Map) (place?.watched ?? false ? watched : notWatched).add(item);
        }
      }
      // The same item can be in two libraries (a "mixed" one and a films one): once each.
      final seen = <String>{};
      final unique = [for (final v in found) if (seen.add(v.id)) v];
      // Someone else was picked while this was reading: it was the last person's.
      if (generation != _generation) return;
      // 0.2.12: a re-read that brings nothing new changes nothing. Before, every one (at start-up
      // and every half hour, while a film played too) sorted and grouped every video again,
      // rebuilt every video screen and wrote the whole catalogue: about two seconds frozen on
      // the test TV. Only places the server has that are newer still come in.
      // (The Videos tab must still have them: switched off for videos and on again, it doesn't.)
      final same = videos.serverVideosOf(s.id).length == _withDownloaded(s.id, st.videos).length &&
          await sameVideos(st.videos, unique);
      // Watched there at the last read and not now (0.2.30): marked not watched on another device.
      // Unless it was watched here since that read, or the server hasn't been told yet.
      final before = st.watchedThere, readBefore = st.syncedMs ?? 0;
      final unmarked = <String, VideoPlace?>{
        if (before != null)
          for (final item in notWatched)
            if (before.contains(item) && !st.pending.containsKey(item))
              if ('jf:${s.id}:$item' case final id when (videos.placeOf(id)?.updatedMs ?? 0) <= readBefore) id: places[id],
      };
      final marksChanged = before == null || before.length != watched.length || !before.containsAll(watched);
      st.watchedThere = watched;
      st.videos = unique;
      st.count = unique.length;
      st.syncedMs = now();
      st.tookMs = watch.elapsedMilliseconds;
      st.status = null;
      st.error = null;
      if (_isVideoServer(servers.byId(s.id) ?? s)) {
        videos.serverSaysNotWatched(unmarked);
        same ? videos.applyServerPlaces(places) : videos.setServerVideos(s.id, _withDownloaded(s.id, unique), places: places);
      }
      // Downloaded videos it found are remembered for everyone (8 Nov).
      if (!same) downloadsChanged();
      if (!same || viewsChanged || marksChanged) await _save();
      notifyListeners();
      startOthers?.call();
      // Film collections shared through this server (9 Nov 2026), now its videos are here.
      if (videos.shareGroups) {
        st.status = 'Sharing collections…';
        notifyListeners();
        await shareGroupsWith(s, client: c);
        st.status = null;
        notifyListeners();
      }
      // Its music (Part 5), started above, done before the videos' pictures (which can take a while).
      await musicJob;
      await comicsJob;
      final cur = servers.byId(s.id) ?? s;
      // Its playlists (Part 8): the list, and the ticked ones' items.
      final pl = playlists;
      if (pl != null && JellyfinPlaylists.readsPlaylists(cur) && generation == _generation) await pl.read(cur, c);
      await _fetchPictures(s, c, pictures, existing);
    } on JellyfinException catch (e) {
      st.status = null;
      st.error = 'Couldn\'t read it: ${e.message}';
    } catch (e) {
      st.status = null;
      st.error = 'Couldn\'t read it: ${hidePath('$e')}';
    }
    // The music and comics finish even when reading the videos went wrong (they never throw).
    startOthers?.call();
    await musicJob;
    await comicsJob;
    notifyListeners();
  }

  /// Error text without addresses' query strings.
  static String hidePath(String s) => s.replaceAll(RegExp(r'\?[^\s)]*'), '');

  // ---- pictures ----

  String _pictureDir(String serverKey) => p.join(storage.artDir, 'server-video', serverKey);

  /// The picture files downloaded for server [serverKey] (normalised paths), from one listing of
  /// its folder (the disk is read in the background; 0.2.12).
  Future<Set<String>> _picturesHere(String serverKey) async {
    final found = <String>{};
    try {
      final dir = Directory(_pictureDir(serverKey));
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          if (e is File && !e.path.endsWith('.tmp')) found.add(p.normalize(e.path));
        }
      }
    } catch (_) {}
    return found;
  }

  /// How often newly downloaded pictures are put on the videos while a big batch comes in
  /// (0.2.12; before, every 12 pictures: each time every video sorted again, every video screen
  /// rebuilt and the whole catalogue saved, which kept the TV slow for minutes).
  static Duration picturesShownEvery = const Duration(seconds: 30);

  Future<void> _fetchPictures(ServerEntry s, JellyfinClient c, List<ServerPicture> jobs, Set<String> existing) async {
    final st = _of(s.id);
    final wanted = <String>{};
    var got = 0;
    final missing = <String, ServerPicture>{};
    for (final j in jobs) {
      final file = p.normalize(j.file);
      wanted.add(file);
      if (!existing.contains(file)) missing[j.file] = j;
    }
    var tried = 0;
    var shownAt = now(), unshown = 0;
    for (final j in missing.values) {
      if (_disposed || _state[s.id] != st) return;
      if (tried++ % 10 == 0) {
        st.status = 'Getting pictures $tried / ${missing.length}';
        notifyListeners();
      }
      final bytes = await c.imageBytes(c.imageUri(j.itemId, j.type, tag: j.tag, maxWidth: j.width));
      if (bytes == null) continue;
      try {
        await Directory(p.dirname(j.file)).create(recursive: true);
        final tmp = File('${j.file}.tmp');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(j.file);
        existing.add(p.normalize(j.file));
        got++;
        unshown++;
      } catch (_) {
        continue;
      }
      // A big batch (the first read of a server): show what's arrived now and then.
      if (now() - shownAt >= picturesShownEvery.inMilliseconds) {
        _applyPictures(s, jobs, existing);
        shownAt = now();
        unshown = 0;
      }
    }
    if (got > 0 && unshown > 0) _applyPictures(s, jobs, existing);
    if (st.status != null) {
      st.status = null;
      notifyListeners();
    }
    // Pictures no longer used go.
    try {
      final dir = Directory(_pictureDir(s.id));
      if (await dir.exists()) {
        await for (final e in dir.list()) {
          if (e is File && !wanted.contains(p.normalize(e.path))) {
            try {
              await e.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  /// Puts the downloaded pictures on the videos.
  void _applyPictures(ServerEntry s, List<ServerPicture> jobs, Set<String> existing) {
    final st = _of(s.id);
    final thumbs = <String, String>{}, covers = <String, String>{}, seasons = <String, String>{}, backdrops = <String, String>{};
    for (final j in jobs) {
      if (j.person || !existing.contains(p.normalize(j.file))) continue;
      (j.backdrop ? backdrops : (j.season ? seasons : (j.cover ? covers : thumbs)))[j.videoId] = j.file;
    }
    st.videos = [
      for (final v in st.videos)
        if (thumbs[v.id] != null || covers[v.id] != null || seasons[v.id] != null || backdrops[v.id] != null)
          v.withPictures(thumb: thumbs[v.id], cover: covers[v.id], seasonCover: seasons[v.id], backdrop: backdrops[v.id])
        else
          v,
    ];
    if (_isVideoServer(servers.byId(s.id) ?? s)) videos.setServerVideos(s.id, st.videos);
    unawaited(_save());
  }

  // ---- playing (RemoteVideoSource) ----

  final Map<String, String> _problems = {};

  @override
  String? serverNameOf(VideoItem v) {
    final key = remoteServerOf(v.id);
    return key == null ? null : servers.byId(key)?.name;
  }

  @override
  String? problemFor(VideoItem v) => _problems[v.id];

  // ---- the PC's subtitle service (20 Nov 2026) ----

  final Map<String, SubtitleServiceClient> _subtitleServices = {};

  /// The subtitle service on the machine running this video's Jellyfin server, or null for a
  /// video that isn't from a server. Whether it's actually there is only known by asking it.
  SubtitleServiceClient? subtitleServiceFor(VideoItem v) {
    final key = remoteServerOf(v.id);
    if (key == null) return null;
    final base = SubtitleServiceClient.besideJellyfin(_state[key]?.base ?? servers.byId(key)?.url);
    if (base == null) return null;
    return _subtitleServices.putIfAbsent('$base', () => SubtitleServiceClient(base));
  }

  /// Reads this video's server again, so subtitles found or made on the PC show up.
  Future<void> readServerOf(VideoItem v) async {
    final key = remoteServerOf(v.id);
    final s = key == null ? null : servers.byId(key);
    if (s != null) await sync(s);
  }

  // ---- backgrounds (23 Dec 2026): one chosen in HomeTunes goes to the server too, so Jellyfin's own
  // apps and every other device show it ----

  /// Whether "Use it on … too" was ticked last time.
  bool get sendBackgrounds => _sendBackgrounds;
  bool _sendBackgrounds = true;
  set sendBackgrounds(bool on) {
    if (on == _sendBackgrounds) return;
    _sendBackgrounds = on;
    unawaited(_save());
  }

  VideoItem? _onServer(VideoCollection c) =>
      opensAsFilm(c) || opensAsShow(c) ? c.main.where((v) => isRemoteVideoId(v.id)).firstOrNull : null;

  /// The Jellyfin server that film or show [c] comes from, or null (files on this device, or a
  /// folder of clips).
  ServerEntry? backgroundServerOf(VideoCollection c) {
    final v = _onServer(c);
    final key = v == null ? null : remoteServerOf(v.id);
    return key == null ? null : servers.byId(key);
  }

  /// Makes [jpeg] the background of [c] on its server. Null when done, else why not.
  Future<String?> sendBackground(VideoCollection c, List<int> jpeg) => _changeBackground(c, (client, item, sent) async {
        final tag = await client.addBackdrop(item, jpeg, replacing: sent[item]);
        tag == null ? sent.remove(item) : sent[item] = tag;
      });

  /// Takes the background HomeTunes put on [c]'s server off again (the server's own shows once
  /// more); nothing to do when there isn't one. Null when done, else why not.
  Future<String?> takeBackBackground(VideoCollection c) async {
    final s = backgroundServerOf(c);
    if (s == null || _of(s.id).sentBackdrops.isEmpty) return null;
    return _changeBackground(c, (client, item, sent) async {
      final tag = sent[item];
      if (tag == null) return;
      await client.removeBackdrop(item, tag);
      sent.remove(item);
    });
  }

  Future<String?> _changeBackground(
      VideoCollection c, Future<void> Function(JellyfinClient client, String item, Map<String, String> sent) change) async {
    final v = _onServer(c), s = backgroundServerOf(c);
    final id = v == null ? null : remoteItemOf(v.id);
    if (s == null || id == null) return 'It doesn\'t come from a Jellyfin server.';
    try {
      var client = await _signedIn(s);
      String item;
      try {
        item = await client.backdropOwner(id);
      } on JellyfinException catch (e) {
        if (!e.signedOut) rethrow;
        await secrets?.delete(tokenKey(s));
        client = await _signedIn(s, fresh: true);
        item = await client.backdropOwner(id);
      }
      await change(client, item, _of(s.id).sentBackdrops);
      await _save();
      unawaited(sync(s)); // (its other pages here use the server's)
      return null;
    } on JellyfinException catch (e) {
      if (e.status == 403) {
        return '${s.name} only lets administrators change pictures. Make this user an administrator in Jellyfin\'s '
            'dashboard, or sign in to ${s.name} as one in Settings › Servers.';
      }
      return e.message;
    } catch (e) {
      return 'Couldn\'t reach ${s.name} just now.';
    }
  }

  /// Each video server's own collections of films (box sets, 9 Nov 2026), with HomeTunes' ids
  /// for the films (`jf:<server>:<item>`): offered as suggested film collections. A server that
  /// can't be reached is skipped.
  Future<List<ServerFilmSet>> boxSets() async {
    final out = <ServerFilmSet>[];
    for (final s in videoServers) {
      try {
        final c = await _signedIn(s);
        for (final b in await c.boxSets().timeout(const Duration(seconds: 20))) {
          // Already one of the user's (shared, 9 Nov): not a suggestion.
          if (videos.groups.linkedTo(s.id, b.id) != null) continue;
          out.add((name: b.name, server: s.name, ids: [for (final i in b.items) 'jf:${s.id}:$i'], link: (server: s.id, id: b.id)));
        }
      } catch (_) {
        // Not signed in, or away: no suggestions from it this time.
      }
    }
    return out;
  }

  @override
  Future<List<VideoSegment>?> segmentsFor(VideoItem v) async {
    final key = remoteServerOf(v.id), item = remoteItemOf(v.id);
    final s = key == null ? null : servers.byId(key);
    if (s == null || item == null) return null;
    try {
      final c = await _signedIn(s);
      return segmentsFromJellyfin(await c.mediaSegments(item));
    } on JellyfinException {
      return null;
    }
  }

  @override
  Future<VideoAddress?> streamFor(VideoItem v, {bool converted = false, Duration? start, int? burnSubtitle}) async {
    final key = remoteServerOf(v.id), item = remoteItemOf(v.id);
    final s = key == null ? null : servers.byId(key);
    if (s == null || item == null) {
      _problems[v.id] = 'The server this video was on has been removed from Settings › Servers.';
      return null;
    }
    if (!s.uses.contains(MediaKind.videos)) {
      _problems[v.id] = '${s.name} is switched off for videos in Settings › Servers.';
      return null;
    }
    JellyfinClient c;
    try {
      c = await _signedIn(s);
    } on JellyfinException catch (e) {
      _problems[v.id] = 'Can\'t play this from ${s.name}: ${e.message}';
      return null;
    }
    _problems.remove(v.id);
    final ext = p.extension(v.path).replaceFirst('.', '');
    // A converted copy (0.2.7) comes in segments (HLS): the player knows its whole length and can
    // go anywhere in it. (As one file sent while it was made, the player only knew as much of it
    // as had arrived: The Lion King showed 19 minutes long, and going further didn't work.)
    // (14 Nov 2026) [burnSubtitle]: a picture subtitle the server draws onto the converted copy.
    final convert = converted || burnSubtitle != null;
    final uri = convert
        ? c.hlsUri(item, maxHeight: 1080, playSessionId: _playSession(v.id), burnSubtitle: burnSubtitle)
        : c.streamUri(item, container: ext.isEmpty ? null : ext);
    return VideoAddress(
      uri.toString(),
      headers: c.mediaHeaders,
      remote: true,
      converted: convert,
      burnedSubtitle: burnSubtitle,
      subtitles: [
        for (final sub in v.subtitles)
          if (serverSubtitleInfo(sub) case final t?)
            // Files beside it always; text ones inside it for a converted copy (14 Nov 2026: a
            // converted copy carries none of its own, so they were lost). The original has them.
            if (t.format != null && (!t.embedded || convert))
              (uri: c.subtitleUri(item, t.index, t.format!).toString(), label: t.label, language: t.language),
      ],
    );
  }

  /// Where to download [v] from (0.2.3): the original file, or with [maxHeight] a smaller copy
  /// the server converts; the sign-in goes in the headers. Also its subtitle files. Null when the
  /// server can't be signed in to ([problemFor] says why).
  ///
  /// A converted copy (0.2.7) comes from the server's segmented playlist (JellyfinClient.hlsUri),
  /// fetched segment by segment into one .ts file ([hls]), so the download knows its progress and
  /// is only done when it has everything.
  Future<({String url, Map<String, String> headers, String ext, List<({String url, String format})> subtitles, bool hls})?>
      downloadRequest(VideoItem v, {int? maxHeight}) async {
    final key = remoteServerOf(v.id), item = remoteItemOf(v.id);
    final s = key == null ? null : servers.byId(key);
    if (s == null || item == null) {
      _problems[v.id] = 'The server this video was on has been removed from Settings › Servers.';
      return null;
    }
    JellyfinClient c;
    try {
      c = await _signedIn(s);
    } on JellyfinException catch (e) {
      _problems[v.id] = 'Can\'t download this from ${s.name}: ${e.message}';
      return null;
    }
    final ext = maxHeight == null ? p.extension(v.path).replaceFirst('.', '') : 'ts';
    return (
      url: (maxHeight == null ? c.downloadUri(item) : c.hlsUri(item, maxHeight: maxHeight, playSessionId: _downloadSession(v.id)))
          .toString(),
      headers: c.mediaHeaders,
      ext: ext.isEmpty ? 'mkv' : ext,
      hls: maxHeight != null,
      subtitles: [
        for (final sub in v.subtitles)
          if (serverSubtitle(sub) case final t?) (url: c.subtitleUri(item, t.index, t.format).toString(), format: t.format),
      ],
    );
  }

  // A session of its own for a download, so the server never mixes it up with something playing.
  String _downloadSession(String id) => 'dl${deviceId.hashCode.toRadixString(16)}${id.hashCode.toRadixString(16)}${now().toRadixString(16)}';

  // One play session per video opened, so the server can tell them apart.
  final Map<String, String> _sessions = {};
  String _playSession(String id) => _sessions[id] ??= '${deviceId.hashCode.toRadixString(16)}${now().toRadixString(16)}';

  // When each video last told the server where it was, and whether it was paused then.
  final Map<String, (int, bool)> _lastProgress = {};

  @override
  void started(VideoItem v, Duration at, {bool converted = false}) {
    _sessions.remove(v.id);
    _lastProgress[v.id] = (now(), false);
    _tell(v, (c, item) => c.reportStart(item, at, playSessionId: _playSession(v.id), converted: converted));
  }

  @override
  void progress(VideoItem v, Duration at, Duration length, {required bool paused}) {
    final last = _lastProgress[v.id];
    final t = now();
    if (last != null && last.$2 == paused && t - last.$1 < progressEvery.inMilliseconds) return;
    _lastProgress[v.id] = (t, paused);
    _tell(
      v,
      (c, item) => c.reportProgress(item, at, paused: paused, playSessionId: _playSession(v.id)),
      // If it can't be sent, the place is sent at the next sync.
      orLater: {'positionMs': at.inMilliseconds, 'watched': false, 'updatedMs': t},
    );
  }

  @override
  void stopped(VideoItem v, Duration at, Duration length) {
    _lastProgress.remove(v.id);
    final watched = videos.placeOf(v.id)?.watched ?? false;
    final t = now();
    _tell(
      v,
      (c, item) async {
        await c.reportStopped(item, at, playSessionId: _playSession(v.id));
        // HomeTunes' own idea of "near the end" decides watched, so both agree.
        if (watched) await c.setPlayed(item, true);
      },
      orLater: {'positionMs': at.inMilliseconds, 'watched': watched, 'updatedMs': t},
    );
    _sessions.remove(v.id);
  }

  @override
  void watchedChanged(Iterable<VideoItem> list, bool watched) {
    final t = now();
    for (final v in list) {
      _tell(
        v,
        (c, item) async {
          await c.setPlayed(item, watched);
          if (!watched) await c.setPlace(item, position: Duration.zero, played: false);
        },
        orLater: {'positionMs': 0, 'watched': watched, 'updatedMs': t},
      );
    }
  }

  /// Sends something to [v]'s server in the background. If it can't be sent and [orLater] is
  /// given, it's kept and sent at the next sync.
  void _tell(VideoItem v, Future<void> Function(JellyfinClient c, String item) send, {Map<String, Object>? orLater}) {
    final key = remoteServerOf(v.id), item = remoteItemOf(v.id);
    final s = key == null ? null : servers.byId(key);
    if (s == null || item == null) return;
    unawaited(() async {
      try {
        final c = await _signedIn(s);
        await send(c, item);
        if (_state[s.id]?.pending.remove(item) != null) await _savePending();
      } catch (_) {
        if (orLater == null) return;
        _of(s.id).pending[item] = orLater;
        await _savePending();
      }
    }());
  }

  /// Sends places and watched marks that couldn't be sent before (watched while the server was off).
  Future<void> _sendPending(ServerEntry s, JellyfinClient c) async {
    final st = _of(s.id);
    if (st.pending.isEmpty) return;
    for (final e in Map.of(st.pending).entries) {
      final ms = e.value['updatedMs'];
      try {
        // Watched further on another device since (0.2.30): that place stays, as for audiobooks.
        final theirs = ms is int ? await c.lastPlayed(e.key) : null;
        if (theirs != null && theirs.millisecondsSinceEpoch > (ms as int)) {
          st.pending.remove(e.key);
          continue;
        }
        await c.setPlace(
          e.key,
          position: Duration(milliseconds: (e.value['positionMs'] as int?) ?? 0),
          played: e.value['watched'] == true,
          when: ms is int ? DateTime.fromMillisecondsSinceEpoch(ms) : null,
        );
        st.pending.remove(e.key);
      } on JellyfinException catch (x) {
        // Gone from the server: nothing to send it to.
        if (x.status == 404 || x.status == 400) st.pending.remove(e.key);
        if (!x.fromServer) break;
      }
    }
    await _savePending();
  }

  /// Reads and syncs finish in the background; one that finishes after this was closed down
  /// (the app closing, a test ending) has no one left to tell (0.2.5: seen in tests on a busy PC).
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _resync?.cancel();
    _offlineTimer?.cancel();
    servers.removeListener(_onServers);
    _shareTimer?.cancel();
    if (identical(videos.remote, this)) {
      videos.remote = null;
      videos.serverFilmSets = null;
      videos.onGroupsChanged = null;
      videos.serverPreviewSheets = null;
    }
    for (final c in _clients.values) {
      c.close();
    }
    super.dispose();
  }
}

/// Whether [a] and [b] hold the same videos with the same details, in the same order (0.2.12: a
/// server re-read that changed nothing). A few hundred at a time, letting the screen draw in
/// between.
@visibleForTesting
Future<bool> sameVideos(List<VideoItem> a, List<VideoItem> b) async {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id || !sameJson(a[i].toJson(), b[i].toJson())) return false;
    if (i % 250 == 249) await Future<void>.delayed(Duration.zero);
  }
  return true;
}

/// Deep equality of JSON-shaped values (maps, lists, strings, numbers, booleans, null).
@visibleForTesting
bool sameJson(Object? x, Object? y) {
  if (x is Map && y is Map) {
    if (x.length != y.length) return false;
    for (final e in x.entries) {
      if (!y.containsKey(e.key) || !sameJson(e.value, y[e.key])) return false;
    }
    return true;
  }
  if (x is List && y is List) {
    if (x.length != y.length) return false;
    for (var i = 0; i < x.length; i++) {
      if (!sameJson(x[i], y[i])) return false;
    }
    return true;
  }
  return x == y;
}

/// A picture to download for a server video.
class ServerPicture {
  final String videoId, itemId, type, file;
  final String? tag;
  final int width;

  /// The collection's poster, rather than the video's own picture.
  final bool cover;

  /// The season's poster (10 Dec 2026, media redesign Part 6).
  final bool season;

  /// The wide picture behind the film's or show's page (23 Dec 2026).
  final bool backdrop;

  /// A cast member's photo (Part 7): kept for the details, not put on the video.
  final bool person;
  const ServerPicture(this.videoId, this.itemId, this.type, this.tag, this.file, this.width,
      {this.cover = false, this.season = false, this.backdrop = false, this.person = false});
}

/// A subtitle file the server keeps beside a video, as kept in [VideoItem.subtitles]. Null for
/// the others (inside the video, or pictures: [serverSubtitleInfo]).
({int index, String format, String label, String? language})? serverSubtitle(String s) {
  final t = serverSubtitleInfo(s);
  if (t == null || t.embedded || t.format == null) return null;
  return (index: t.index, format: t.format!, label: t.label, language: t.language);
}

/// The subtitle files the server keeps beside [v] (what downloads fetch), in order.
List<String> serverSubtitleFiles(VideoItem v) => [for (final s in v.subtitles) if (serverSubtitle(s) != null) s];

/// Any subtitle the server knows of for a video (14 Nov 2026): a file beside it, or one inside
/// it ([embedded]); text (with its [format]) or pictures ([format] null: DVD and Blu-ray ones).
({int index, String? format, String label, String? language, bool embedded, bool forced, bool sdh})? serverSubtitleInfo(
    String s) {
  if (!s.startsWith('jfsub:')) return null;
  try {
    final j = jsonDecode(s.substring(6));
    if (j is! Map || j['i'] is! int) return null;
    final f = j['f'] is String ? j['f'] as String : null;
    if (f == null && j['p'] != 1) return null;
    return (
      index: j['i'] as int,
      format: f,
      label: (j['t'] as String?) ?? 'Subtitles',
      language: j['l'] as String?,
      embedded: j['e'] == 1,
      forced: j['fo'] == 1,
      sdh: j['hi'] == 1,
    );
  } catch (_) {
    return null;
  }
}

/// Subtitles made of pictures (DVD, Blu-ray, DVB), by Jellyfin's or mpv's codec name: the TVs
/// and phone draw subtitles themselves and can only draw text (14 Nov 2026).
bool isPictureSubtitleCodec(String? codec) => const {
      'pgssub', 'hdmv_pgs_subtitle', 'pgs', 'dvdsub', 'dvd_subtitle', 'vobsub', 'dvbsub', 'dvb_subtitle', 'xsub',
    }.contains(codec?.trim().toLowerCase());

/// The file format to ask for a text subtitle in, from Jellyfin's codec name (null: a picture
/// subtitle, which can't be fetched on its own).
String? _subtitleFormat(Object? codec) => switch ('$codec'.toLowerCase()) {
      'srt' || 'subrip' => 'srt',
      'ass' => 'ass',
      'ssa' => 'ssa',
      'vtt' || 'webvtt' => 'vtt',
      _ => null,
    };

/// Where the server says you got to in an item, from its UserData; null when you haven't
/// started it there.
VideoPlace? placeFromJellyfin(Object? userData) {
  if (userData is! Map) return null;
  final position = durationOfTicks(userData['PlaybackPositionTicks']);
  final played = userData['Played'] == true;
  final last = userData['LastPlayedDate'] is String ? DateTime.tryParse(userData['LastPlayedDate'] as String) : null;
  if (!played && position <= Duration.zero) return null;
  // With no date, the server's mark counts as older than anything HomeTunes has.
  return VideoPlace(position: position, watched: played, updatedMs: last?.millisecondsSinceEpoch ?? 1);
}

/// "Season 3" and "Specials" are what the season number already says.
String? _seasonTitle(Object? name) {
  if (name is! String) return null;
  final n = name.trim();
  if (n.isEmpty || RegExp(r'^(season|series|staffel|saison|temporada)\s*\d+$', caseSensitive: false).hasMatch(n)) return null;
  if (n.toLowerCase() == 'specials') return null;
  return n;
}

/// A series' details, worked out once per read (Part 7).
final _showInfos = Expando<({VideoInfo? info})>('show info');

/// A Jellyfin item's ratings and extra details (Part 7, 10 Dec 2026): CommunityRating (out of
/// 10), CriticRating (%), the first tagline, studios, directors, writers and up to [castLimit]
/// actors from People, OriginalTitle (when it isn't the name), PremiereDate and the IMDb / TMDb
/// ids. [photo] is given each actor with a picture and returns the file their photo goes in.
@visibleForTesting
VideoInfo? jellyfinInfo(Map<String, dynamic> j, String Function(String person, String tag) photo, {int castLimit = 15}) {
  String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
  final people = j['People'] is List ? (j['People'] as List).whereType<Map>().toList() : const <Map>[];
  List<String> named(String type) => [
        for (final x in people)
          if (x['Type'] == type && text(x['Name']) != null) text(x['Name'])!,
      ];
  final cast = <CastMember>[];
  for (final x in people) {
    if (cast.length >= castLimit) break;
    final name = text(x['Name']);
    if (x['Type'] != 'Actor' && x['Type'] != 'GuestStar' || name == null) continue;
    final id = x['Id'], tag = x['PrimaryImageTag'];
    final hasPhoto = id is String && tag is String && RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(id);
    cast.add(CastMember(name, role: text(x['Role']), photo: hasPhoto ? photo(id, tag) : null));
  }
  final ids = j['ProviderIds'] is Map ? j['ProviderIds'] as Map : const {};
  final name = text(j['Name']);
  final original = text(j['OriginalTitle']);
  final premiere = text(j['PremiereDate']);
  final info = VideoInfo(
    audience: VideoInfo.score(j['CommunityRating']),
    critics: VideoInfo.percent(j['CriticRating']),
    tagline: j['Taglines'] is List ? (j['Taglines'] as List).map(text).whereType<String>().firstOrNull : null,
    studios: j['Studios'] is List ? [for (final s in j['Studios'] as List) if (s is Map) ?text(s['Name'])] : const [],
    directors: named('Director'),
    writers: named('Writer'),
    originalTitle: original != null && original.toLowerCase() != name?.toLowerCase() ? original : null,
    premiered: premiere == null || premiere.length < 10 ? premiere : premiere.substring(0, 10),
    imdbId: text(ids['Imdb'] ?? ids['IMDB']),
    tmdbId: text(ids['Tmdb'] ?? ids['TMDB']),
    cast: cast,
  );
  return info.isEmpty ? null : info;
}

/// One Jellyfin item as a video, with the pictures to download for it; null when it isn't one.
@visibleForTesting
({VideoItem video, List<ServerPicture> pictures})? videoFromJellyfin(
  Map<String, dynamic> j, {
  required String serverKey,
  required JellyfinView view,
  Map<String, Map<String, dynamic>> series = const {},
  required String pictureDir,
  Set<String>? existing,
}) {
  final itemId = j['Id'];
  final type = j['Type'];
  if (itemId is! String || type is! String || !ServerVideosModel.videoTypes.contains(type)) return null;
  final id = 'jf:$serverKey:$itemId';
  final name = (j['Name'] as String?)?.trim();
  final sources = j['MediaSources'] is List ? j['MediaSources'] as List : const [];
  final source = sources.isNotEmpty && sources.first is Map ? sources.first as Map : const {};
  var container = (source['Container'] ?? j['Container'] ?? 'mkv').toString().split(',').first.trim().toLowerCase();
  if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(container)) container = 'mkv';
  final episode = type == 'Episode';
  final seriesId = j['SeriesId'] as String?;
  final show = seriesId == null ? null : series[seriesId];
  final genres = j['Genres'] is List ? (j['Genres'] as List).whereType<String>().toList() : const <String>[];
  final showGenres = show?['Genres'] is List ? (show!['Genres'] as List).whereType<String>().toList() : const <String>[];
  final added = j['DateCreated'] is String ? DateTime.tryParse(j['DateCreated'] as String) : null;
  final collection = episode
      ? ((j['SeriesName'] as String?)?.trim().isNotEmpty ?? false ? (j['SeriesName'] as String).trim() : (name ?? 'Series'))
      : type == 'Movie'
          ? (name ?? 'Film')
          : (view.name.isEmpty ? 'Home videos' : view.name);
  // The library's own name when it says what kind of thing it is (0.2.5: the user's "Anime"
  // library was filed as TV, so anime couldn't be told apart); "Shows" / "Movies" and the like
  // come out as TV and Films (video_types.dart).
  final named = videoType(view.name);
  final category = switch (view.collectionType) {
    'tvshows' => named == null || named == 'Films' ? 'TV' : named,
    'movies' => named == null || named == 'TV' ? 'Films' : named,
    // Home videos, Music videos and mixed libraries (Part 8): their own name as the type.
    _ => episode ? 'TV' : (type == 'Movie' ? 'Films' : named),
  };
  final subtitles = <String>[];
  final streams = source['MediaStreams'] is List ? source['MediaStreams'] as List : const [];
  // The picture's format (0.2.8): old ones (DivX 3, XviD) are decoded in software on Android.
  String? videoCodec;
  for (final st in streams) {
    if (st is Map && st['Type'] == 'Video' && st['Codec'] is String && (st['Codec'] as String).trim().isNotEmpty) {
      videoCodec = (st['Codec'] as String).trim().toLowerCase();
      break;
    }
  }
  // Every subtitle the server knows of (14 Nov 2026: the ones inside the video too, and picture
  // ones). Files beside it are added to the player; the text ones inside it are fetched as files
  // for a converted copy (which carries none); picture ones are drawn into a converted copy on
  // the TVs and phone, which can only show text subtitles.
  for (final st in streams) {
    if (st is! Map || st['Type'] != 'Subtitle' || st['Index'] is! int) continue;
    final external = st['IsExternal'] == true;
    final format = _subtitleFormat(st['Codec']);
    final picture = format == null && isPictureSubtitleCodec('${st['Codec']}');
    if (format == null && !picture) continue;
    final label = (st['DisplayTitle'] ?? st['Title'] ?? st['Language'] ?? 'Subtitles').toString();
    subtitles.add('jfsub:${jsonEncode({
      'i': st['Index'],
      'f': ?format,
      if (picture) 'p': 1,
      if (!external) 'e': 1,
      't': label,
      if (st['Language'] is String) 'l': st['Language'],
      // Forced (only the parts in another language) and for people who can't hear (19 Dec 2026).
      if (st['IsForced'] == true) 'fo': 1,
      if (st['IsHearingImpaired'] == true) 'hi': 1,
    })}');
  }
  // The sound tracks' languages (19 Dec 2026, Part 9: shown on the film and show pages).
  final sound = <LangTrack>[
    for (final st in streams)
      if (st is Map && st['Type'] == 'Audio')
        LangTrack(
          language: st['Language'] is String ? st['Language'] as String : null,
          title: st['Title'] is String && (st['Title'] as String).trim().isNotEmpty ? (st['Title'] as String).trim() : null,
          channels: st['Channels'] is int ? st['Channels'] as int : null,
          isDefault: st['IsDefault'] == true,
        ),
  ];

  // Pictures: the video's own (an episode's still, a film's wide picture) and the collection's
  // poster (the series', or the film's own).
  final tags = j['ImageTags'] is Map ? j['ImageTags'] as Map : const {};
  final backdrops = j['BackdropImageTags'] is List ? j['BackdropImageTags'] as List : const [];
  final jobs = <ServerPicture>[];
  String file(String item, String kind, String? tag) =>
      p.join(pictureDir, '$item-$kind-${(tag ?? 'x').replaceAll(RegExp(r'[^A-Za-z0-9]'), '')}.jpg');
  void add(String item, String kind, String? tag, int width, {bool cover = false, bool season = false}) =>
      jobs.add(ServerPicture(id, item, kind, tag, file(item, kind, tag), width, cover: cover, season: season));
  if (episode) {
    if (tags['Primary'] is String) add(itemId, 'Primary', tags['Primary'] as String, ServerVideosModel.thumbWidth);
    if (seriesId != null && j['SeriesPrimaryImageTag'] is String) {
      add(seriesId, 'Primary', j['SeriesPrimaryImageTag'] as String, ServerVideosModel.posterWidth, cover: true);
    }
    // The season's own poster (10 Dec 2026, media redesign Part 6), when the server has one.
    final seasonId = j['SeasonId'] as String?;
    final seasonTags = seasonId == null ? null : series[seasonId]?['ImageTags'];
    if (seasonTags is Map && seasonTags['Primary'] is String) {
      add(seasonId!, 'Primary', seasonTags['Primary'] as String, ServerVideosModel.posterWidth, season: true);
    }
  } else {
    if (tags['Thumb'] is String) {
      add(itemId, 'Thumb', tags['Thumb'] as String, ServerVideosModel.thumbWidth);
    } else if (backdrops.isNotEmpty && backdrops.first is String) {
      add(itemId, 'Backdrop', backdrops.first as String, ServerVideosModel.thumbWidth);
    } else if (tags['Primary'] is String) {
      add(itemId, 'Primary', tags['Primary'] as String, ServerVideosModel.thumbWidth);
    }
    if (tags['Primary'] is String) add(itemId, 'Primary', tags['Primary'] as String, ServerVideosModel.posterWidth, cover: true);
  }
  // The wide picture behind its page (23 Dec 2026): the series' or the film's backdrop, which the
  // server takes from backdrop.jpg / fanart.jpg in the folder, or finds online. Its own file name:
  // a film's small copy of the same picture may be its thumbnail.
  final wide = episode ? (show?['BackdropImageTags'] ?? j['ParentBackdropImageTags']) : backdrops;
  final wideOf = episode ? seriesId : itemId;
  if (wideOf != null && wide is List && wide.isNotEmpty && wide.first is String) {
    final tag = wide.first as String;
    jobs.add(ServerPicture(id, wideOf, 'Backdrop', tag, file(wideOf, 'BackdropWide', tag), ServerVideosModel.backdropWidth, backdrop: true));
  }
  // [existing] (0.2.12): the picture files already downloaded, listed once per sync in the
  // background, instead of asking the disk about each one here (about 12,000 checks for the
  // user's ~5,900 videos, on the thread that draws the screen).
  String? have(bool cover, {bool season = false, bool backdrop = false}) {
    for (final x in jobs) {
      if (!x.person && x.cover == cover && x.season == season && x.backdrop == backdrop && (existing?.contains(p.normalize(x.file)) ?? File(x.file).existsSync())) return x.file;
    }
    return null;
  }

  final video = VideoItem(
    id: id,
    path: 'jellyfin://$serverKey/$itemId.$container',
    title: name == null || name.isEmpty ? 'Video' : name,
    collection: collection,
    category: category,
    season: episode && j['ParentIndexNumber'] is int ? j['ParentIndexNumber'] as int : null,
    episode: episode && j['IndexNumber'] is int ? j['IndexNumber'] as int : null,
    seasonTitle: episode ? _seasonTitle(j['SeasonName']) : null,
    year: j['ProductionYear'] is int ? j['ProductionYear'] as int : (show?['ProductionYear'] as int?),
    // Every genre the server has (4 Nov 2026: only the first was kept), the series' for an
    // episode that has none of its own.
    genre: genreLine(genres.isNotEmpty ? genres : showGenres),
    description: (j['Overview'] as String?)?.trim().isEmpty ?? true ? null : (j['Overview'] as String).trim(),
    duration: durationOfTicks(j['RunTimeTicks']),
    width: j['Width'] is int && (j['Width'] as int) > 0 ? j['Width'] as int : null,
    height: j['Height'] is int && (j['Height'] as int) > 0 ? j['Height'] as int : null,
    sizeBytes: source['Size'] is int ? source['Size'] as int : null,
    addedMs: added?.millisecondsSinceEpoch,
    showPlot: (show?['Overview'] as String?)?.trim().isEmpty ?? true ? null : (show!['Overview'] as String).trim(),
    subtitles: subtitles,
    thumb: have(false),
    cover: have(true),
    seasonCover: have(false, season: true),
    backdrop: have(false, backdrop: true),
    info: jellyfinInfo(j, (person, tag) {
      final f = file(person, 'Primary', tag);
      jobs.add(ServerPicture(id, person, 'Primary', tag, f, ServerVideosModel.personWidth, person: true));
      return f;
    }),
    // Once per series and read (its cast photos are fetched once, not for every episode).
    showInfo: show == null
        ? null
        : (_showInfos[show] ??= (
            info: jellyfinInfo(show, (person, tag) {
              final f = file(person, 'Primary', tag);
              jobs.add(ServerPicture(id, person, 'Primary', tag, f, ServerVideosModel.personWidth, person: true));
              return f;
            })
          )).info,
    videoCodec: videoCodec,
    // Only the sound here: the server's subtitles are all in [subtitles] already.
    languages: VideoLanguages(sound: sound),
  );
  return (video: video, pictures: jobs);
}

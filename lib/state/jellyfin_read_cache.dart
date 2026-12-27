// Faster Jellyfin reads (Part 8, 14 Dec 2026). The user: "with larger numbers of files it can take
// a while, is there a way to speed this process up?" Every sync used to ask the server for every
// song and video again with all their details (11,029 songs took about 28 s on their own).
//
// Now what each library gave is kept here (one file per library and kind, in this person's data
// folder, not in backups: it can always be read again), and a later sync asks for:
//   1. a light list: every item's id, name and this user's place / watched mark only (no details
//      or pictures), in big pages, to see what's there and what was deleted;
//   2. the items the server saved since the last read (Jellyfin's minDateLastSaved), in full;
//   3. any item in the light list that neither the kept copy nor (2) has, by id (so something new
//      always comes in, even if the server's clock and this device's disagree).
// The kept items get the light list's place and watched mark, so the answer is what a full read
// would have given, and the code that turns items into songs and videos is unchanged.
//
// A full read still happens the first time, once a day, when the details asked for change, and
// if this device's clock went backwards.
import 'dart:io';

import 'package:path/path.dart' as p;

import '../services/jellyfin_client.dart';
import '../services/storage.dart';

class _Kept {
  _Kept({required this.ask, required this.fullMs, required this.sinceMs, required this.items});

  /// What was asked for (types and details): asking for something else means a full read.
  final String ask;

  /// When the last full read started, and the last read of any kind.
  final int fullMs;
  int sinceMs;

  /// The items in the order the server gave them, by id.
  Map<String, Map<String, dynamic>> items;

  Map<String, dynamic> toJson() => {
        'ask': ask,
        'fullMs': fullMs,
        'sinceMs': sinceMs,
        'items': items.values.toList(),
      };

  static _Kept? fromJson(Object? j) {
    if (j is! Map || j['ask'] is! String || j['fullMs'] is! int || j['sinceMs'] is! int || j['items'] is! List) return null;
    return _Kept(
      ask: j['ask'] as String,
      fullMs: j['fullMs'] as int,
      sinceMs: j['sinceMs'] as int,
      items: {
        for (final x in j['items'] as List)
          if (x is Map && x['Id'] is String) x['Id'] as String: Map<String, dynamic>.from(x),
      },
    );
  }
}

class JellyfinReadCache {
  JellyfinReadCache(this.storage);

  /// This person's data folder.
  Storage storage;

  /// The time now (tests set their own).
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  /// A full read at least this often, to catch anything the server changed without saying.
  static const fullEvery = Duration(hours: 24);

  /// "Changed since" starts this much before the last read, for clocks that disagree a little.
  static const margin = Duration(minutes: 10);

  /// Items per page: full items, and the light list.
  static const fullPage = 500;
  static const lightPage = 2000;

  /// Full items with their cast (films and series): the server takes far longer over each, so
  /// fewer at once (0.2.35).
  static const castPage = 100;
  static int pageFor(List<String> fields) => fields.contains('People') ? castPage : fullPage;

  /// Items asked for by id at once.
  static const idsAtOnce = 100;

  final Map<String, _Kept?> _kept = {};

  /// How the last read of each list went, for tests: 'full' or 'changes'.
  final Map<String, String> lastRead = {};

  static String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_');

  static String fileName(String serverId, String key) => 'jfcache_${_safe(serverId)}_${_safe(key)}.json';

  /// Another person (profiles): their own kept reads.
  void useStorage(Storage s) {
    storage = s;
    _kept.clear();
  }

  /// [serverId] was removed or signed in as someone else: what was kept for it goes.
  Future<void> forget(String serverId) async {
    final prefix = 'jfcache_${_safe(serverId)}_';
    _kept.removeWhere((name, _) => name.startsWith(prefix));
    try {
      await for (final e in storage.root.list()) {
        if (e is File && p.basename(e.path).startsWith(prefix)) await e.delete();
      }
    } catch (_) {}
  }

  Future<_Kept?> _load(String name) async {
    if (_kept.containsKey(name)) return _kept[name];
    _Kept? k;
    try {
      k = _Kept.fromJson(await storage.read(name));
    } catch (_) {}
    return _kept[name] = k;
  }

  Future<void> _save(String name) async {
    final k = _kept[name];
    if (k != null) await storage.write(name, k.toJson());
  }

  /// Everything of [types] in library [parentId], as [JellyfinClient.items] with [fields] would
  /// give it, read the fast way when it can be. [key] names the list (library and kind).
  Future<List<Map<String, dynamic>>> items(
    JellyfinClient c, {
    required String serverId,
    required String key,
    required String parentId,
    required List<String> types,
    required List<String> fields,
    JellyfinProgress? onProgress,
  }) async {
    final name = fileName(serverId, key);
    final ask = '${types.join(',')}|${fields.join(',')}';
    final started = now();
    final k = await _load(name);
    if (k == null || k.ask != ask || started - k.fullMs > fullEvery.inMilliseconds || started < k.sinceMs) {
      final all = await c.items(parentId: parentId, types: types, fields: fields, pageSize: pageFor(fields), onProgress: onProgress);
      _kept[name] = _Kept(ask: ask, fullMs: started, sinceMs: started, items: {
        for (final j in all)
          if (j['Id'] is String) j['Id'] as String: j,
      });
      lastRead[key] = 'full';
      await _save(name);
      return all;
    }
    lastRead[key] = 'changes';
    final light = await c.items(parentId: parentId, types: types, light: true, pageSize: lightPage, onProgress: onProgress);
    final changed = await c.items(
      parentId: parentId,
      types: types,
      fields: fields,
      pageSize: pageFor(fields),
      changedSince: DateTime.fromMillisecondsSinceEpoch(k.sinceMs - margin.inMilliseconds),
    );
    final byId = {...k.items};
    var dirty = changed.isNotEmpty;
    for (final j in changed) {
      if (j['Id'] is String) byId[j['Id'] as String] = j;
    }
    final missing = [
      for (final l in light)
        if (l['Id'] is String && !byId.containsKey(l['Id'])) l['Id'] as String,
    ];
    for (var i = 0; i < missing.length; i += idsAtOnce) {
      final some = missing.sublist(i, i + idsAtOnce > missing.length ? missing.length : i + idsAtOnce);
      for (final j in await c.items(parentId: parentId, types: types, fields: fields, ids: some, pageSize: fullPage)) {
        if (j['Id'] is String) byId[j['Id'] as String] = j;
      }
      dirty = true;
    }
    final out = <Map<String, dynamic>>[];
    for (final l in light) {
      final id = l['Id'];
      final full = id is String ? byId[id] : null;
      if (full == null) continue;
      // This user's place and watched mark as they are now.
      out.add(l.containsKey('UserData') ? {...full, 'UserData': l['UserData']} : full);
    }
    if (out.length != k.items.length) dirty = true;
    k.items = {for (final j in out) j['Id'] as String: j};
    k.sinceMs = started;
    // Only written when something changed: a quiet re-read writes nothing.
    if (dirty) await _save(name);
    return out;
  }
}

// Two kinds of backup (0.2.18; the user, 15 Nov 2026: "I want 2 types of backups, 1 per profile,
// and a second to be the whole system, I want backups to hold the profiles, any data connected to
// them like pins icons ect and even server connections (but not passwords)").
//
//  * A profile backup: one person's own things (their profile with its name, colour, icon,
//    picture and PIN; playlists, likes, edits, places in books and videos, bookmarks, equaliser,
//    history, TV words, their own settings, and their server sign-ins and own servers).
//  * An everything backup: the shared things (folders, servers, library, lyrics, videos,
//    downloads list, the device's settings), every profile as above, and the profile choices
//    (on or off, open with the last one).
//
// Passwords are never in either: they live in the device's protected storage, and anything
// called "password" is taken out of every file on the way in and on the way out. A PIN is kept
// only as its salted hash (as profiles.json keeps it).
//
// This file only reads and writes the data; state/backup_coordinator.dart works the profiles and
// reloads the app around it. Older (version 1) backups still go through AppBackup.restore.
import 'dart:typed_data';

import 'app_backup.dart';
import 'storage.dart';

class SystemBackup {
  /// A person's own data files (ProfilesModel.personalFiles without the servers' lists, which
  /// are read again from the servers). settings.json and my_servers.json are handled apart.
  static const personFiles = [
    'edits.json',
    'video_edits.json',
    'video_places.json',
    'playlists.json',
    'listening.json',
    'bookmarks.json',
    'equalizer.json',
    'history.json',
    'tv_words.json',
    'server_videos_pending.json',
    'server_books_pending.json',
    // Part 8: which Jellyfin playlists were ticked (the playlists themselves are read again).
    'server_playlists.json',
    // The Digital Books tab: what's finished and the favourite series.
    'comics.json',
  ];

  /// The person's own server sign-ins and servers (ServersModel.mineFile).
  static const signInsFile = 'my_servers.json';

  /// Everyone's files, in the data folder.
  static const sharedFiles = ['settings.json', 'library.json', 'lyrics.json', 'videos.json', 'servers.json', 'downloads.json'];

  // ---- making backups ----

  /// One person's own files from [from] (their profile folder, or the data folder with profiles
  /// off), ready for a backup. [settings] and [signIns] are given when profiles are off (their
  /// own settings are mixed in with everyone's then, and their sign-ins are in servers.json).
  static Future<Map<String, dynamic>> readPerson(Storage from, String root,
      {Map<String, dynamic>? settings, Map<String, dynamic>? signIns}) async {
    final files = <String, dynamic>{};
    for (final name in personFiles) {
      final j = await from.read(name);
      if (j != null) files[name] = AppBackup.toPortable(j, root);
    }
    final s = settings ?? await from.read('settings.json');
    if (s is Map) files['settings.json'] = AppBackup.toPortable(s, root);
    final si = signIns ?? await from.read(signInsFile);
    if (si is Map) files[signInsFile] = si;
    return withoutPasswords(files) as Map<String, dynamic>;
  }

  /// The shared files from the data folder [data], ready for a backup. The settings lose
  /// [personalKeys] (each person's own, kept with them): left in, a restore would hand them to
  /// whoever is using HomeTunes. Downloads keep what's kept offline and the settings, not this
  /// device's files or folder.
  static Future<Map<String, dynamic>> readShared(Storage data, {required Set<String> personalKeys}) async {
    final root = data.root.path;
    final files = <String, dynamic>{};
    for (final name in sharedFiles) {
      final j = await data.read(name);
      if (j == null) continue;
      files[name] = AppBackup.toPortable(j, root);
    }
    final s = files['settings.json'];
    if (s is Map) s.removeWhere((k, _) => personalKeys.contains(k));
    final d = files['downloads.json'];
    if (d is Map) {
      d.remove('entries');
      final ds = d['settings'];
      if (ds is Map) ds..remove('folder')..remove('backgroundNoticeShown');
    }
    return withoutPasswords(files) as Map<String, dynamic>;
  }

  /// A profile backup of [person] ([entry]: their profile, or null with profiles off).
  static Future<Uint8List> packProfile({
    required Storage data,
    required Map<String, dynamic>? entry,
    required Map<String, dynamic> person,
  }) async =>
      AppBackup.pack({
        'kind': 'profile',
        'files': <String, dynamic>{},
        // Pictures they chose (and every profile's picture, which are small) always go in.
        'art': await AppBackup.collectArt(data, includeCoverCache: false),
        'people': [
          {'entry': ?_entryOut(entry), 'files': person},
        ],
      });

  /// An everything backup: [shared] files, [people] (each an entry and their files), and the
  /// profile choices.
  static Future<Uint8List> packEverything({
    required Storage data,
    required Map<String, dynamic> shared,
    required List<({Map<String, dynamic>? entry, Map<String, dynamic> files})> people,
    required bool profilesOn,
    required bool openLast,
    required int? lastPerson,
    required bool includeCoverCache,
  }) async =>
      AppBackup.pack({
        'kind': 'everything',
        'files': shared,
        'art': await AppBackup.collectArt(data, includeCoverCache: includeCoverCache),
        'profiles': {'on': profilesOn, 'openLast': openLast, 'last': ?lastPerson},
        'people': [
          for (final x in people) {'entry': ?_entryOut(x.entry), 'files': x.files},
        ],
      });

  static Map<String, dynamic>? _entryOut(Map<String, dynamic>? entry) =>
      entry == null ? null : withoutPasswords({...entry}) as Map<String, dynamic>;

  /// [json] with every "password" taken out, at any depth.
  static Object? withoutPasswords(Object? json) {
    if (json is Map) {
      return {
        for (final e in json.entries)
          if (e.key != 'password') e.key as String: withoutPasswords(e.value),
      };
    }
    if (json is List) return [for (final v in json) withoutPasswords(v)];
    return json;
  }

  // ---- restoring a person ----

  /// One of a backup person's files as this device would keep it (paths local again, anything
  /// that could be misused taken out, no passwords). Empty when it isn't there.
  static Map<String, dynamic> personFile(PersonBackup person, String name, String root) {
    final j = person.files[name];
    if (j is! Map) return <String, dynamic>{};
    final local = Map<String, dynamic>.from(AppBackup.fromPortable(withoutPasswords(j), root) as Map);
    return AppBackup.sanitize(name, local, root);
  }

  /// Puts [person]'s own files into [dest], their profile folder. [merge]: combined with what's
  /// there (see [mergeFile]); otherwise theirs replace it (and files of theirs that the backup
  /// doesn't have are removed, so nothing of the old person stays mixed in).
  static Future<void> restorePerson(Storage dest, PersonBackup person, {required bool merge, required String root}) async {
    for (final name in [...personFiles, 'settings.json', signInsFile]) {
      final theirs = personFile(person, name, root);
      final has = person.files[name] is Map;
      if (!merge) {
        if (has) {
          await _put(dest, name, theirs);
        } else {
          await dest.remove(name);
        }
        continue;
      }
      if (!has) continue;
      final here = await dest.read(name);
      await _put(dest, name, mergeFile(name, here is Map ? Map<String, dynamic>.from(here) : <String, dynamic>{}, theirs));
    }
  }

  /// Puts [person]'s own files into the data folder [data] (profiles off). Their settings go in
  /// with everyone's, and their server sign-ins become the user names in servers.json.
  static Future<void> restorePersonIntoData(Storage data, PersonBackup person, {required bool merge}) async {
    final root = data.root.path;
    for (final name in personFiles) {
      final theirs = personFile(person, name, root);
      final has = person.files[name] is Map;
      if (!has) {
        if (!merge) await data.remove(name);
        continue;
      }
      final here = merge ? await data.read(name) : null;
      await _put(data, name, merge ? mergeFile(name, here is Map ? Map<String, dynamic>.from(here) : {}, theirs) : theirs);
    }
    final s = personFile(person, 'settings.json', root);
    if (s.isNotEmpty) {
      final here = await data.read('settings.json');
      final current = here is Map ? Map<String, dynamic>.from(here) : <String, dynamic>{};
      await _put(data, 'settings.json', merge ? {...s, ...current} : {...current, ...s});
    }
    final si = personFile(person, signInsFile, root);
    if (si.isNotEmpty) {
      final here = await data.read('servers.json');
      await _put(data, 'servers.json', applySignIns(here is Map ? Map<String, dynamic>.from(here) : {}, si, merge: merge));
    }
  }

  /// servers.json with a person's sign-ins ([signIns], as in my_servers.json) as its user names,
  /// and their own servers added. [merge]: a user name already set here is kept.
  static Map<String, dynamic> applySignIns(Map<String, dynamic> servers, Map<String, dynamic> signIns, {required bool merge}) {
    final names = signIns['signIns'] is Map ? Map<String, dynamic>.from(signIns['signIns'] as Map) : <String, dynamic>{};
    final list = [
      for (final s in (servers['servers'] as List? ?? const []))
        if (s is Map)
          () {
            final m = Map<String, dynamic>.from(s);
            final name = names[m['id']];
            final hasName = ((m['username'] as String?) ?? '').isNotEmpty;
            if (name is String && name.isNotEmpty && !(merge && hasName)) m['username'] = name;
            return m;
          }(),
    ];
    final seen = {for (final s in list) _sameServer(s)};
    for (final s in (signIns['servers'] as List? ?? const [])) {
      if (s is Map && seen.add(_sameServer(s))) list.add(Map<String, dynamic>.from(s));
    }
    return {...servers, 'servers': list};
  }

  static String _sameServer(Map s) => '${s['type']}|${s['url']}|${s['username'] ?? ''}';

  /// One of a person's files: what's [here] and what's in the backup ([theirs]) together.
  ///  * edits (songs, books, videos): the backup's win for the same thing;
  ///  * places in videos and books: the latest for each;
  ///  * playlists, likes, favourites, bookmarks, history, finished comics: both;
  ///  * equaliser: this device's choices, with the backup's own presets added;
  ///  * settings: this device's win;
  ///  * server sign-ins: this device's win, the backup's own servers are added;
  ///  * anything else: this device's, or the backup's if there's nothing here.
  static Map<String, dynamic> mergeFile(String name, Map<String, dynamic> here, Map<String, dynamic> theirs) {
    if (here.isEmpty) return theirs;
    if (theirs.isEmpty) return here;
    Map<String, dynamic> part(Map<String, dynamic> m, String key) =>
        m[key] is Map ? Map<String, dynamic>.from(m[key] as Map) : <String, dynamic>{};
    List<Object?> both(String key) => {...(here[key] as List? ?? const []), ...(theirs[key] as List? ?? const [])}.toList();
    // The later of the two for each thing.
    Map<String, dynamic> latest(Map<String, dynamic> mine, Map<String, dynamic> other, String when) {
      int at(Object? v) => v is Map && v[when] is int ? v[when] as int : -1;
      return {...mine, for (final e in other.entries) if (at(e.value) > at(mine[e.key])) e.key: e.value};
    }

    switch (name) {
      case 'edits.json':
        return {...here, ...theirs};
      case 'video_edits.json':
        return {
          for (final k in {...here.keys, ...theirs.keys})
            k: here[k] is Map && theirs[k] is Map ? {...part(here, k), ...part(theirs, k)} : (theirs[k] ?? here[k]),
        };
      case 'video_places.json':
        final places = part(here, 'places');
        int updated(Object? v) => v is Map ? ((v['updatedMs'] as int?) ?? 0) : -1;
        for (final e in part(theirs, 'places').entries) {
          if (updated(e.value) > updated(places[e.key])) places[e.key] = e.value;
        }
        return {
          for (final k in {...here.keys, ...theirs.keys})
            k: switch (k) {
              'places' => places,
              'favourites' => both('favourites'),
              _ => here[k] is Map && theirs[k] is Map ? {...part(here, k), ...part(theirs, k)} : (theirs[k] ?? here[k]),
            },
        };
      case 'playlists.json':
        return AppBackup.mergePlaylists(here, theirs);
      case 'listening.json':
        return {...here, 'books': AppBackup.mergeListening(here['books'], theirs['books'])};
      case 'bookmarks.json':
        final seen = <Object?>{};
        return {
          ...here,
          'bookmarks': [
            for (final b in [...(here['bookmarks'] as List? ?? const []), ...(theirs['bookmarks'] as List? ?? const [])])
              if (b is Map && seen.add(b['id'])) b,
          ],
        };
      case 'comics.json':
        return {
          'finished': {...part(theirs, 'finished'), ...part(here, 'finished')},
          'favourites': both('favourites'),
          'places': latest(part(here, 'places'), part(theirs, 'places'), 'atMs'),
          'styles': {...part(theirs, 'styles'), ...part(here, 'styles')},
        };
      case 'history.json':
        return {'played': AppBackup.mergeHistory(here['played'], theirs['played'])};
      case 'equalizer.json':
        final mine = here['custom'] as List? ?? const [];
        final ids = {for (final c in mine) if (c is Map) c['id']};
        return {
          ...here,
          'custom': [...mine, for (final c in (theirs['custom'] as List? ?? const [])) if (c is Map && !ids.contains(c['id'])) c],
        };
      case 'settings.json':
        return {...theirs, ...here};
      case signInsFile:
        final mine = [...(here['servers'] as List? ?? const [])];
        final seen = {for (final s in mine) if (s is Map) _sameServer(s)};
        return {
          'signIns': {...part(theirs, 'signIns'), ...part(here, 'signIns')},
          'servers': [...mine, for (final s in (theirs['servers'] as List? ?? const [])) if (s is Map && seen.add(_sameServer(s))) s],
        };
      default:
        return here;
    }
  }

  static Future<void> _put(Storage dest, String name, Map<String, dynamic> json) async {
    if (!await dest.write(name, json)) {
      throw StateError('Couldn\'t save the ${Storage.describe(name)} from the backup');
    }
  }
}

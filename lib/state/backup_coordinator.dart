// Profile and everything backups (0.2.18; services/system_backup.dart has the why): making them
// from the profiles on this device, and putting them back, which means working the profiles
// (adding, renaming, switching on or off) and pointing the app at the right files afterwards.
// Settings › Backup & restore uses it; older backups still restore through
// LibraryModel.restoreBackup.
import 'dart:typed_data';

import '../services/app_backup.dart';
import '../services/storage.dart';
import '../services/system_backup.dart';
import 'library_model.dart';
import 'profiles_model.dart';
import 'servers_model.dart';
import 'settings/settings_groups.dart' show SettingScope;

/// What a profile backup is put into.
enum ProfileRestore {
  /// A new profile (profiles are switched on first if they're off).
  addNew,

  /// The person using HomeTunes now: theirs and the backup's together.
  mergeIntoMine,

  /// The person using HomeTunes now: the backup's replace theirs (name, picture and PIN too).
  replaceMine,
}

/// What the restore did, for the message afterwards.
class BackupRestoreResult {
  const BackupRestoreResult({this.missingFolders = const [], this.added = const [], this.hasServers = false});

  /// Folders from the backup that aren't on this device.
  final List<String> missingFolders;

  /// Profiles that were added.
  final List<String> added;

  /// The backup has servers or sign-ins: their passwords need entering on this device.
  final bool hasServers;
}

class BackupCoordinator {
  BackupCoordinator({required this.data, required this.library, required this.profiles, this.servers});

  final Storage data;
  final LibraryModel library;
  final ProfilesModel profiles;
  final ServersModel? servers;

  /// The settings that are each person's own (they go with the person, not the shared things).
  Set<String> get _personalKeys => {
        for (final e in library.settings.scopes.entries)
          if (e.value == SettingScope.profile) e.key,
      };

  /// The person using HomeTunes now, for a backup (their settings and sign-ins as they are now).
  Future<Map<String, dynamic>> _me() async {
    await profiles.host?.saveEverything();
    await library.saveSettingsNow();
    final mine = library.settings.toJsonFor(SettingScope.profile);
    if (profiles.on) return SystemBackup.readPerson(profiles.session.storage, data.root.path, settings: mine);
    return SystemBackup.readPerson(data, data.root.path,
        settings: mine, signIns: servers?.currentSignIns() ?? profiles.host?.currentSignIns());
  }

  /// The name for this person in messages and file names.
  String get myName => profiles.on ? (profiles.current?.name ?? 'Profile') : (profiles.byId(profiles.last)?.name ?? 'You');

  /// A backup of the person using HomeTunes now.
  Future<Uint8List> backUpProfile() async {
    final entry = profiles.on ? profiles.current?.toJson() : profiles.byId(profiles.last)?.toJson();
    return SystemBackup.packProfile(data: data, entry: entry, person: await _me());
  }

  /// A backup of everything on this device, with every profile.
  Future<Uint8List> backUpEverything({bool includeCoverCache = true}) async {
    final me = await _me();
    final root = data.root.path;
    final people = <({Map<String, dynamic>? entry, Map<String, dynamic> files})>[];
    int? lastPerson;
    // With profiles off, the person whose things are in the data folder is [profiles.last] (if
    // profiles were ever on); the others are still kept in their folders.
    final mineId = profiles.on ? profiles.currentId : profiles.last;
    if (!profiles.on && profiles.byId(mineId) == null) {
      people.add((entry: null, files: me));
      lastPerson = 0;
    }
    for (final pr in profiles.profiles) {
      if (pr.id == mineId) {
        lastPerson = people.length;
        people.add((entry: pr.toJson(), files: me));
      } else {
        people.add((entry: pr.toJson(), files: await SystemBackup.readPerson(data.forProfile(pr.id), root)));
      }
    }
    return SystemBackup.packEverything(
      data: data,
      shared: await SystemBackup.readShared(data, personalKeys: _personalKeys),
      people: people,
      profilesOn: profiles.on,
      openLast: profiles.openLast,
      lastPerson: lastPerson,
      includeCoverCache: includeCoverCache,
    );
  }

  /// Puts a profile backup back ([how]). [reloadOthers] reads the other models again.
  Future<BackupRestoreResult> restoreProfile(BackupContents backup, ProfileRestore how,
      {required Future<void> Function() reloadOthers}) async {
    final person = backup.people.first;
    final root = data.root.path;
    final undo = await backUpEverything(includeCoverCache: false);
    final added = <String>[];
    await library.restoreWith(undo, () async {
      await AppBackup.restoreArt(root, backup.art);
      switch (how) {
        case ProfileRestore.addNew:
          if (!profiles.on) await profiles.turnOn();
          final p = await profiles.adopt(person.entry ?? {'name': person.name});
          await SystemBackup.restorePerson(data.forProfile(p.id), person, merge: false, root: root);
          added.add(p.name);
        case ProfileRestore.mergeIntoMine || ProfileRestore.replaceMine:
          final merge = how == ProfileRestore.mergeIntoMine;
          if (profiles.on) {
            final id = profiles.currentId!;
            await SystemBackup.restorePerson(data.forProfile(id), person, merge: merge, root: root);
            if (person.entry != null) await profiles.takeEntry(id, person.entry!, merge: merge);
          } else {
            await SystemBackup.restorePersonIntoData(data, person, merge: merge);
          }
          // Read this person's things again.
          await profiles.host?.use(profiles.session.storage, split: profiles.on);
      }
    });
    await reloadOthers();
    await library.afterRestore();
    return BackupRestoreResult(added: added, hasServers: _hasServers(person));
  }

  /// Puts an everything backup back: [merge] adds its profiles to these (the same name is the
  /// same person) and combines the shared things; otherwise this device becomes the backup's.
  Future<BackupRestoreResult> restoreEverything(BackupContents backup,
      {required bool merge, required Future<void> Function() reloadOthers}) async {
    final root = data.root.path;
    final undo = await backUpEverything(includeCoverCache: false);
    final added = <String>[];
    late RestoreResult shared;
    final wasSplit = profiles.on;

    Future<void> writeReplace() async {
      shared = await AppBackup.restore(data, backup, merge: false, onlyShared: true);
      // The profiles, keeping the backup's ids where they're good (each only once).
      final taken = <String>{};
      final list = <Profile>[];
      final ids = <int, String>{};
      for (final (i, person) in backup.people.indexed) {
        if (person.entry == null) continue;
        final given = person.entry!['id'];
        final id = given is String && ProfilesModel.goodId.hasMatch(given) && !taken.contains(given) ? given : profiles.newId(taken);
        taken.add(id);
        final pr = Profile.fromJson({...person.entry!, 'id': id});
        if (pr == null) continue;
        list.add(pr);
        ids[i] = id;
      }
      final lastIndex = backup.lastPerson ?? 0;
      final on = backup.profilesOn && list.isNotEmpty;
      await profiles.replaceAll(list, on: on, openLast: backup.openLast, last: ids[lastIndex]);
      for (final (i, person) in backup.people.indexed) {
        final id = ids[i];
        if (!on && i == lastIndex) {
          // Profiles off: this person's things are in the data folder.
          await SystemBackup.restorePersonIntoData(data, person, merge: false);
        } else if (id != null) {
          await SystemBackup.restorePerson(data.forProfile(id), person, merge: false, root: root);
        }
      }
      // Profiles on: nobody's own files stay in the data folder.
      if (on) {
        for (final f in ProfilesModel.personalFiles) {
          await data.remove(f);
        }
      }
    }

    Future<void> writeMerge() async {
      shared = await AppBackup.restore(data, backup, merge: true, onlyShared: true);
      final people = backup.people;
      if (people.isEmpty) return;
      final lastIndex = (backup.lastPerson ?? 0).clamp(0, people.length - 1);
      if (!profiles.on && (backup.profilesOn || people.length > 1)) {
        // Their profiles come in as profiles: the person here becomes the one who was using
        // HomeTunes when the backup was made (the two are taken to be the same person).
        final b = people[lastIndex].entry;
        await profiles.turnOn(name: people[lastIndex].name, colour: b == null ? null : Profile.fromJson({...b, 'id': 'p1'})?.colour);
      }
      if (!profiles.on) {
        await SystemBackup.restorePersonIntoData(data, people[lastIndex], merge: true);
        return;
      }
      for (final (i, person) in people.indexed) {
        final here = profiles.byName(person.name) ?? (i == lastIndex && profiles.profiles.length == 1 ? profiles.current : null);
        if (here != null) {
          await SystemBackup.restorePerson(data.forProfile(here.id), person, merge: true, root: root);
          if (person.entry != null) await profiles.takeEntry(here.id, person.entry!, merge: true);
        } else {
          final p = await profiles.adopt(person.entry ?? {'name': person.name});
          await SystemBackup.restorePerson(data.forProfile(p.id), person, merge: false, root: root);
          added.add(p.name);
        }
      }
    }

    await library.restoreWith(undo, () async {
      await AppBackup.restoreArt(root, backup.art);
      if (merge) {
        await writeMerge();
      } else {
        await writeReplace();
      }
      // Read the profiles again and point the app at the person using it now.
      final current = profiles.currentId;
      await profiles.load();
      if (merge && current != null && profiles.byId(current) != null && profiles.on) {
        profiles.currentId = current;
        profiles.last = current;
      }
      profiles.chosen = !profiles.needsChoosing;
      await profiles.host?.use(profiles.session.storage, split: profiles.on);
      // Switching profiles off just now saved the last person's sign-ins into the servers list,
      // over the backup's: put the backup's back.
      if (wasSplit && !profiles.on) await writeReplace();
    });
    await reloadOthers();
    await library.afterRestore();
    return BackupRestoreResult(
      missingFolders: shared.missingFolders,
      added: added,
      hasServers: backup.people.any(_hasServers) || ((backup.files['servers.json'] as Map?)?['servers'] as List? ?? const []).isNotEmpty,
    );
  }

  static bool _hasServers(PersonBackup person) {
    final si = person.files[SystemBackup.signInsFile];
    return si is Map && (((si['signIns'] as Map?) ?? const {}).isNotEmpty || ((si['servers'] as List?) ?? const []).isNotEmpty);
  }
}

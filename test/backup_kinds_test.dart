// Profile and everything backups (0.2.18; services/system_backup.dart, state/backup_coordinator.dart):
// an everything backup carries every profile (name, colour, picture, PIN, own files, settings and
// server sign-ins) and the shared things to another device; a profile backup adds one person;
// merging joins people by name; and no password is ever written into a backup.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/app_backup.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/system_backup.dart';
import 'package:hometunes/state/backup_coordinator.dart';
import 'package:hometunes/state/bookmarks_model.dart';
import 'package:hometunes/state/equalizer_model.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/listening_model.dart';
import 'package:hometunes/state/play_history.dart';
import 'package:hometunes/state/playlists_model.dart';
import 'package:hometunes/state/profiles_model.dart';
import 'package:hometunes/state/settings/settings_groups.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:path/path.dart' as p;

/// A device: its data folder and the models main.dart would make.
class Device {
  Device(this.dir) : storage = Storage.at(dir);
  final Directory dir;
  final Storage storage;
  late ProfilesModel profiles;
  late LibraryModel lib;
  late PlaylistsModel playlists;
  late ListeningModel listening;
  late BookmarksModel bookmarks;
  late EqualizerModel equalizer;
  late PlayHistory history;
  late VideoLibraryModel videos;

  Future<void> open() async {
    profiles = ProfilesModel(storage);
    await profiles.load();
    final mine = profiles.session.storage;
    lib = LibraryModel(storage, personal: mine, splitSettings: profiles.on);
    playlists = PlaylistsModel(mine);
    listening = ListeningModel(mine);
    bookmarks = BookmarksModel(mine);
    equalizer = EqualizerModel(mine);
    history = PlayHistory(mine);
    await Future.wait([lib.load(), playlists.load(), listening.load(), bookmarks.load(), equalizer.load(), history.load()]);
    videos = VideoLibraryModel(storage, lib, personal: mine);
    await videos.load();
    profiles.host = _Host(this);
  }

  BackupCoordinator get backups => BackupCoordinator(data: storage, library: lib, profiles: profiles);

  Future<void> reloadOthers() async {
    await Future.wait([playlists.load(), listening.load(), bookmarks.load(), equalizer.load(), history.load()]);
    await videos.load();
  }

  Map<String, dynamic>? json(String rel) {
    final f = File(p.joinAll([dir.path, ...rel.split('/')]));
    return f.existsSync() ? jsonDecode(f.readAsStringSync()) as Map<String, dynamic> : null;
  }

  void dispose() {
    videos.dispose();
    history.dispose();
  }
}

class _Host implements ProfileHost {
  _Host(this.d);
  final Device d;

  @override
  Future<void> saveEverything() async {
    await d.lib.flushPendingSaves();
    await d.videos.flushPendingSaves();
    await d.equalizer.flush();
    await d.playlists.flush();
  }

  @override
  Map<String, dynamic> personalSettings() => d.lib.settings.toJsonFor(SettingScope.profile);

  @override
  Future<void> use(Storage personal, {required bool split}) async {
    await d.lib.usePersonal(personal, split: split);
    await Future.wait([
      d.playlists.useStorage(personal),
      d.listening.useStorage(personal),
      d.bookmarks.useStorage(personal),
      d.equalizer.useStorage(personal),
      d.history.useStorage(personal),
      d.videos.usePersonal(personal),
    ]);
  }

  @override
  Future<void> saveSettings() => d.lib.saveSettingsNow();

  @override
  Map<String, dynamic> currentSignIns() => {'signIns': <String, String>{}, 'servers': <Object>[]};
}

void main() {
  final made = <Device>[];
  Future<void> liked(Device d, List<String> ids) async {
    await d.profiles.session.storage.write('playlists.json', {'liked': ids});
    await d.playlists.load();
  }

  Future<Device> device() async {
    final d = Device(Directory.systemTemp.createTempSync('hometunes_backups'));
    await d.open();
    made.add(d);
    return d;
  }

  tearDown(() async {
    for (final d in made) {
      d.dispose();
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
    for (final d in made) {
      try {
        d.dir.deleteSync(recursive: true);
      } catch (_) {}
    }
    made.clear();
  });

  /// The first device: Sam (with a PIN, a textSize and a server sign-in) and Kim, each with
  /// their own likes, and a Jellyfin server for everyone.
  Future<Device> twoPeople() async {
    final a = await device();
    await a.storage.write('servers.json', {
      'servers': [
        {'id': 's1', 'type': 'jellyfin', 'name': 'Home', 'url': 'http://example.invalid:8096', 'username': '', 'uses': ['videos']},
      ],
    });
    await a.profiles.turnOn(name: 'Sam');
    await liked(a, ['a']);
    await a.lib.settings.appearance.setLook(textSize: 1.3);
    await a.profiles.setPin('1234');
    await a.profiles.session.storage.write(SystemBackup.signInsFile, {
      'signIns': {'s1': 'sam'},
      // A password where none belongs: it must never reach a backup.
      'servers': [
        {'id': 's9', 'type': 'jellyfin', 'name': 'Mine', 'url': 'http://mine.invalid', 'username': 'sam', 'password': 'secret'},
      ],
    });
    final kim = await a.profiles.add(name: 'Kim');
    await a.profiles.switchTo(kim.id);
    await liked(a, ['k']);
    await a.profiles.switchTo('p1');
    return a;
  }

  test('an everything backup puts every profile on another device (Replace)', () async {
    final a = await twoPeople();
    final bytes = await a.backups.backUpEverything();
    expect(utf8.decode(gzip.decode(bytes)).contains('secret'), isFalse, reason: 'no password in a backup');

    final b = await device();
    final backup = AppBackup.read(bytes);
    expect(backup.kind, BackupKind.everything);
    expect(backup.people.map((x) => x.name), ['Sam', 'Kim']);
    expect(backup.people.first.hasPin, isTrue);
    await b.backups.restoreEverything(backup, merge: false, reloadOthers: b.reloadOthers);

    expect(b.profiles.on, isTrue);
    expect(b.profiles.profiles.map((x) => x.name), ['Sam', 'Kim']);
    expect(b.profiles.byName('Sam')!.hasPin, isTrue);
    expect(b.profiles.current?.name, 'Sam');
    final sam = b.profiles.byName('Sam')!.id, kim = b.profiles.byName('Kim')!.id;
    expect(b.json('profiles/$sam/playlists.json')?['liked'], ['a']);
    expect(b.json('profiles/$kim/playlists.json')?['liked'], ['k']);
    // Sam's own settings went with Sam, not into everyone's.
    expect(b.json('profiles/$sam/settings.json')?['textSize'], 1.3);
    expect(b.json('settings.json')?.containsKey('textSize'), isFalse);
    // The server for everyone, and Sam's sign-in and own server (without the password).
    expect((b.json('servers.json')?['servers'] as List).single['url'], 'http://example.invalid:8096');
    final signIns = b.json('profiles/$sam/${SystemBackup.signInsFile}')!;
    expect(signIns['signIns'], {'s1': 'sam'});
    expect((signIns['servers'] as List).single['password'], isNull);
    // And the app shows Sam's things now.
    expect(b.playlists.liked, ['a']);
    expect(b.lib.settings.appearance.textSize, 1.3);
    // Nobody's own files are left in the data folder.
    expect(File(p.join(b.dir.path, 'playlists.json')).existsSync(), isFalse);
  });

  test('merging an everything backup joins people by name and adds the rest', () async {
    final a = await twoPeople();
    final backup = AppBackup.read(await a.backups.backUpEverything());

    final b = await device();
    await b.profiles.turnOn(name: 'sam'); // the same person, any case
    await liked(b, ['z']);
    await b.backups.restoreEverything(backup, merge: true, reloadOthers: b.reloadOthers);

    expect(b.profiles.profiles.map((x) => x.name), ['sam', 'Kim']);
    expect(b.profiles.current?.name, 'sam');
    expect(b.playlists.liked, ['z', 'a']);
    expect(b.profiles.current!.hasPin, isTrue, reason: 'a PIN it hadn\'t got is filled in');
    expect(b.json('profiles/${b.profiles.byName('Kim')!.id}/playlists.json')?['liked'], ['k']);
  });

  test('a profile backup is added as a new profile (profiles switched on)', () async {
    final a = await twoPeople();
    final bytes = await a.backups.backUpProfile();
    final backup = AppBackup.read(bytes);
    expect(backup.kind, BackupKind.profile);
    expect(backup.people.single.name, 'Sam');
    expect(utf8.decode(gzip.decode(bytes)).contains('secret'), isFalse);

    final b = await device();
    await liked(b, ['mine']);
    final result = await b.backups.restoreProfile(backup, ProfileRestore.addNew, reloadOthers: b.reloadOthers);
    expect(result.added, ['Sam']);
    expect(result.hasServers, isTrue);
    expect(b.profiles.on, isTrue);
    expect(b.profiles.profiles.map((x) => x.name), ['Me', 'Sam']);
    expect(b.playlists.liked, ['mine'], reason: 'the person here keeps their things');
    final sam = b.profiles.byName('Sam')!;
    expect(sam.hasPin, isTrue);
    expect(b.json('profiles/${sam.id}/playlists.json')?['liked'], ['a']);
    expect(b.json('profiles/${sam.id}/settings.json')?['textSize'], 1.3);
  });

  test('a profile backup can replace the things of the person using HomeTunes', () async {
    final a = await twoPeople();
    final backup = AppBackup.read(await a.backups.backUpProfile());

    final b = await device(); // profiles off
    await liked(b, ['old']);
    await b.backups.restoreProfile(backup, ProfileRestore.replaceMine, reloadOthers: b.reloadOthers);
    expect(b.profiles.on, isFalse);
    expect(b.playlists.liked, ['a']);
    expect(b.lib.settings.appearance.textSize, 1.3);
  });

  test('anything called password is taken out, at any depth', () {
    expect(
      SystemBackup.withoutPasswords({
        'server': {'url': 'u', 'password': 'x'},
        'list': [
          {'password': 'y', 'name': 'n'},
        ],
      }),
      {
        'server': {'url': 'u'},
        'list': [
          {'name': 'n'},
        ],
      },
    );
  });

  test('a person\'s files are ProfilesModel\'s, less the servers\' lists', () {
    expect(
      {...SystemBackup.personFiles, 'server_videos.json', 'server_books.json', 'server_comics.json'},
      {...ProfilesModel.personalFiles},
    );
  });

  test('older backups still read as older', () async {
    final d = await device();
    final backup = AppBackup.read(await d.lib.createBackup());
    expect(backup.kind, BackupKind.older);
  });
}

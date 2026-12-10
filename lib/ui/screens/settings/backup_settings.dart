// Settings › Backup & restore: save all of HomeTunes' own data to one .htbackup file, or load
// one back (merging with what's here, or replacing it).
//
// The actual packing/unpacking is done by AppBackup (services/app_backup.dart) through
// LibraryModel.createBackup / restoreBackup. This page just handles the file picker, the
// "what's in this backup?" dialog, and reloading the other models after a restore.
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/app_backup.dart';
import '../../../services/device_backups.dart';
import '../../../state/backup_coordinator.dart';
import '../../../state/bookmarks_model.dart';
import '../../../state/downloads_model.dart';
import '../../../state/equalizer_model.dart';
import '../../../state/library_model.dart';
import '../../../state/listening_model.dart';
import '../../../state/lyrics_model.dart';
import '../../../state/play_history.dart';
import '../../../state/playlists_model.dart';
import '../../../state/profiles_model.dart';
import '../../../state/servers_model.dart';
import '../../../state/video_library_model.dart';
import '../../theme.dart';
import '../../tv/tv_focus.dart' show tvModeOf;
import '../../tv/tv_options.dart';
import 'settings_widgets.dart';

/// Settings › Backup & restore.
class BackupSettings extends StatefulWidget {
  const BackupSettings({super.key});

  @override
  State<BackupSettings> createState() => BackupSettingsState();
}

class BackupSettingsState extends State<BackupSettings> {
  bool _includeCoverCache = true;
  bool _working = false; // true while exporting/reading/restoring; disables the buttons

  /// Suggested file name, e.g. "HomeTunes-everything-2026-11-15-0930.htbackup" or
  /// "HomeTunes-Bubu-2026-11-15-0930.htbackup" (the time too, so two on one day don't clash).
  String _fileName(String what) {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final safe = what.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    return 'HomeTunes-${safe.isEmpty ? 'backup' : safe}-${d.year}-${two(d.month)}-${two(d.day)}-${two(d.hour)}${two(d.minute)}.${AppBackup.fileExtension}';
  }

  /// The coordinator for profile and everything backups (0.2.18); null without profiles (tests).
  BackupCoordinator? _coordinator(BuildContext context) {
    final profiles = Provider.of<ProfilesModel?>(context, listen: false);
    if (profiles == null) return null;
    final lib = context.read<LibraryModel>();
    return BackupCoordinator(
      data: lib.storage,
      library: lib,
      profiles: profiles,
      servers: Provider.of<ServersModel?>(context, listen: false),
    );
  }

  /// Which backup to make (0.2.18): this profile, or everything. Null: cancelled.
  Future<bool?> _askWhich(BuildContext context, BackupCoordinator c) async {
    final me = c.myName;
    final mine = c.profiles.on ? '$me\'s profile' : 'Your things';
    const everything = 'Everything on this device';
    final mineText = 'Playlists, likes, places, edits, settings, server sign-ins'
        '${c.profiles.on ? ', picture and PIN' : ''}. No passwords.';
    final everythingText = '${c.profiles.profiles.length > 1 ? 'All ${c.profiles.profiles.length} profiles' : 'Your profile'}, '
        'folders, servers, the library and settings. No passwords.';
    if (tvModeOf(context)) {
      bool? chosen;
      await showTvOptions(context, title: 'Export backup', subtitle: 'What should the backup hold?', options: [
        TvOption(everything, Icons.devices, subtitle: everythingText, () => chosen = true),
        TvOption(mine, Icons.person, subtitle: mineText, () => chosen = false),
      ]);
      return chosen;
    }
    return showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(title: const Text('What should the backup hold?'), children: [
        ListTile(
          leading: const Icon(Icons.devices),
          title: const Text(everything),
          subtitle: Text(everythingText),
          onTap: () => Navigator.pop(ctx, true),
        ),
        ListTile(
          leading: const Icon(Icons.person),
          title: Text(mine),
          subtitle: Text(mineText),
          onTap: () => Navigator.pop(ctx, false),
        ),
      ]),
    );
  }

  /// Asks which backup, builds it in memory, then asks where to save it.
  Future<void> _export() async {
    final lib = context.read<LibraryModel>();
    final messenger = ScaffoldMessenger.of(context);
    final tv = tvModeOf(context);
    final c = _coordinator(context);
    final everything = c == null ? null : await _askWhich(context, c);
    if (c != null && everything == null) return;
    if (!mounted) return;
    setState(() => _working = true);
    try {
      final Uint8List bytes;
      final String what;
      if (c == null) {
        bytes = await lib.createBackup(includeCoverCache: _includeCoverCache);
        what = 'backup';
      } else if (everything!) {
        bytes = await c.backUpEverything(includeCoverCache: _includeCoverCache);
        what = 'everything';
      } else {
        bytes = await c.backUpProfile();
        what = c.myName;
      }
      final name = _fileName(what);
      // A TV (14 Nov 2026): no "save a file" screen there, so it goes in HomeTunes' own backups
      // folder on the TV (Import backup… finds it there).
      final tvFolder = tv ? await deviceBackupFolder() : null;
      if (tvFolder != null) {
        final file = await saveDeviceBackup(tvFolder, name, bytes);
        final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
        messenger.showSnackBar(SnackBar(content: Text('Backup saved on this TV ($mb MB): ${file.uri.pathSegments.last}')));
        return;
      }
      // The picker is given the bytes and writes the file itself (on Android the app can't
      // write to the chosen place directly). Null means the user cancelled.
      final saved = await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        dialogTitle: 'Save HomeTunes backup',
      );
      if (saved != null) {
        final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(1);
        messenger.showSnackBar(SnackBar(content: Text('Backup saved ($mb MB)')));
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Couldn\'t make the backup: $e')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// Restores a backup in three steps: read the file, ask Merge or Replace, then restore.
  Future<void> _import() async {
    // Grab all the models now; after the awaits below, `context` may no longer be usable.
    final lib = context.read<LibraryModel>();
    final playlists = context.read<PlaylistsModel>();
    final listening = context.read<ListeningModel>();
    final bookmarks = context.read<BookmarksModel>();
    final lyrics = context.read<LyricsModel>();
    final equalizer = context.read<EqualizerModel>();
    final history = Provider.of<PlayHistory?>(context, listen: false);
    final servers = Provider.of<ServersModel?>(context, listen: false);
    final videos = Provider.of<VideoLibraryModel?>(context, listen: false);
    final downloads = Provider.of<DownloadsModel?>(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final coordinator = _coordinator(context);
    // The page can be rebuilt while the restore runs (on the TV, Settings redraws as the
    // settings reload), so the result is shown over the whole app, not from this page (0.2.5).
    final rootNav = Navigator.of(context, rootNavigator: true);
    final appContext = rootNav.context;
    // After a restore the other models read their files again. Videos and downloads too (0.2.5):
    // they weren't, so their old data stayed in memory and was saved back over what had just
    // been restored (seen on the TV, 29 Oct).
    Future<void> reloadOthers() async {
      await playlists.load();
      await listening.load();
      await bookmarks.load();
      await lyrics.load();
      await equalizer.load();
      await history?.load();
      await servers?.load();
      await videos?.load();
      await downloads?.load();
    }

    // 1. Pick and read the file. A file that isn't a backup (or is from a newer HomeTunes)
    //    throws a FormatException whose message is already written for the user.
    BackupContents backup;
    // A TV (14 Nov 2026): the backups in HomeTunes' own folder on it, newest first.
    final tvFolder = tvModeOf(context) ? await deviceBackupFolder() : null;
    try {
      String? path;
      if (tvFolder != null) {
        final found = deviceBackups(tvFolder);
        if (found.isEmpty) {
          messenger.showSnackBar(const SnackBar(content: Text('No backups on this TV yet. Export backup… saves one here.')));
          return;
        }
        if (!mounted) return;
        await showTvOptions(context, title: 'Choose a backup', subtitle: 'Backups saved on this TV', options: [
          for (final f in found)
            TvOption(f.uri.pathSegments.last, Icons.restore,
                subtitle: '${(f.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB · ${_date(f.statSync().modified)}',
                () => path = f.path),
        ]);
      } else {
        final file = await FilePicker.pickFile(type: FileType.any, dialogTitle: 'Choose a HomeTunes backup');
        path = file?.path;
      }
      final chosen = path;
      if (chosen == null) return;
      setState(() => _working = true);
      backup = AppBackup.read(await File(chosen).readAsBytes());
    } catch (e) {
      if (mounted) setState(() => _working = false);
      messenger.showSnackBar(SnackBar(content: Text(e is FormatException ? e.message : 'Couldn\'t read it: $e')));
      return;
    }
    if (!mounted) return;
    setState(() => _working = false);

    // Profile and everything backups (0.2.18) have their own questions.
    if (coordinator != null && backup.kind != BackupKind.older) {
      await _importNew(coordinator, backup, rootNav: rootNav, messenger: messenger, reloadOthers: reloadOthers);
      return;
    }

    // 2. Show what's in it and ask how to restore. true = Merge, false = Replace,
    //    null = Cancel (or tapped outside the dialog).
    final merge = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore this backup?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (backup.created != null)
            Text('Made ${_date(backup.created!)}${backup.from != null ? ' on ${_os(backup.from!)}' : ''}'),
          const SizedBox(height: 8),
          Text('• ${backup.songCount} songs in the library\n'
              '• ${backup.playlistCount} playlist${backup.playlistCount == 1 ? '' : 's'}, '
              '${backup.likedCount} liked song${backup.likedCount == 1 ? '' : 's'}\n'
              '• ${backup.editCount} edited song${backup.editCount == 1 ? '' : 's'}\n'
              '• your place in ${backup.bookProgressCount} audiobook${backup.bookProgressCount == 1 ? '' : 's'}, '
              '${backup.bookmarkCount} bookmark${backup.bookmarkCount == 1 ? '' : 's'}\n'
              '• ${backup.folders.length} music folder${backup.folders.length == 1 ? '' : 's'}'
              '${backup.hasPassword ? '\n• server password included' : ''}'),
          const SizedBox(height: 12),
          Text(
            'Replace: this device\'s HomeTunes data becomes the backup\'s.\n'
            'Merge: the backup\'s playlists, likes and edits are added to what\'s here.\n\n'
            'Your music files aren\'t touched. A copy of the current data is saved first.',
            style: TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          OutlinedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Merge')),
          FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Replace')),
        ],
      ),
    );
    if (merge == null || !mounted) return;

    // 3. Restore. LibraryModel writes the files, then the other models re-read theirs from disk
    //    (reloadOthers), and finally we explain anything that couldn't be brought across.
    setState(() => _working = true);
    try {
      final result = await lib.restoreBackup(backup, merge: merge, reloadOthers: reloadOthers);
      if (!appContext.mounted) return;
      await showDialog<void>(
        context: appContext,
        builder: (ctx) => AlertDialog(
          title: const Text('Backup restored'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${lib.tracks.length} songs are available on this device.'),
            if (lib.missingTracks.isNotEmpty)
              Text('${lib.missingTracks.length} songs from the backup aren\'t here yet; their details and playlist '
                  'places are kept and are picked up when you add the folder they\'re in.'),
            if (result.missingFolders.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('These folders aren\'t on this device (a USB drive that isn\'t plugged in, or another '
                  'computer\'s), so they weren\'t added. Add them again in Settings › Folders & scanning:'),
              for (final f in result.missingFolders)
                Text('• $f', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
            ],
            if (result.needsPassword) ...[
              const SizedBox(height: 12),
              const Text('The server password wasn\'t in the backup: enter it under Settings › Servers.'),
            ],
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// Restores a profile or everything backup (0.2.18): shows what's in it, asks how, restores,
  /// then says what happened.
  Future<void> _importNew(BackupCoordinator c, BackupContents backup,
      {required NavigatorState rootNav,
      required ScaffoldMessengerState messenger,
      required Future<void> Function() reloadOthers}) async {
    final made = backup.created == null ? '' : 'Made ${_date(backup.created!)}${backup.from != null ? ' on ${_os(backup.from!)}' : ''}';
    final note = TextStyle(color: AppColors.textDim, fontSize: 13);
    String person(PersonBackup x) {
      final extras = [if (x.hasPhoto) 'picture', if (x.hasPin) 'PIN'];
      return '• ${x.name}${extras.isEmpty ? '' : ' (${extras.join(' and ')})'}';
    }

    // The question. Everything: true = Merge, false = Replace. A profile: how to put it back.
    Object? answer;
    if (backup.kind == BackupKind.everything) {
      answer = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore everything?'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (made.isNotEmpty) Text(made),
              const SizedBox(height: 8),
              Text(backup.profilesOn
                  ? '${backup.people.length} profile${backup.people.length == 1 ? '' : 's'}:'
                  : 'Profiles were off on that device.'),
              if (backup.profilesOn) for (final x in backup.people) Text(person(x)),
              const SizedBox(height: 8),
              Text('Also: folders, servers and sign-ins (no passwords), the library and settings.', style: note),
              const SizedBox(height: 12),
              Text(
                'Replace: this device becomes the backup\'s – its profiles, and theirs only.\n'
                'Merge: the backup\'s profiles join these (one with the same name is the same person, '
                'and their things are combined); folders and servers are added.\n\n'
                'Your music and video files aren\'t touched. A copy of everything as it is now is saved first.',
                style: note,
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Merge')),
            FilledButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Replace')),
          ],
        ),
      );
    } else {
      final x = backup.people.first;
      final mine = c.profiles.on ? c.myName : 'your things';
      answer = await showDialog<ProfileRestore>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Restore ${x.name}\'s profile?'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (made.isNotEmpty) Text(made),
              const SizedBox(height: 8),
              Text(person(x)),
              Text('Playlists, likes, places, edits, settings and server sign-ins (no passwords).', style: note),
              const SizedBox(height: 12),
              Text(
                'Add as a new profile: ${x.name} joins the profiles here'
                '${c.profiles.on ? '' : ' (profiles are switched on, and what\'s here now becomes a profile called "Me")'}.\n'
                'Merge: ${x.name}\'s things are added to $mine.\n'
                'Replace: $mine become${c.profiles.on ? 's' : ''} ${x.name}\'s'
                '${c.profiles.on ? ' (name, picture and PIN too)' : ''}.\n\n'
                'A copy of everything as it is now is saved first.',
                style: note,
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, ProfileRestore.addNew), child: const Text('Add as a new profile')),
            OutlinedButton(onPressed: () => Navigator.pop(ctx, ProfileRestore.mergeIntoMine), child: const Text('Merge')),
            FilledButton(onPressed: () => Navigator.pop(ctx, ProfileRestore.replaceMine), child: const Text('Replace')),
          ],
        ),
      );
    }
    if (answer == null || !mounted) return;

    setState(() => _working = true);
    try {
      final result = answer is bool
          ? await c.restoreEverything(backup, merge: answer, reloadOthers: reloadOthers)
          : await c.restoreProfile(backup, answer as ProfileRestore, reloadOthers: reloadOthers);
      if (!rootNav.mounted) return;
      await showDialog<void>(
        context: rootNav.context,
        builder: (ctx) => AlertDialog(
          title: const Text('Backup restored'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (result.added.isNotEmpty)
              Text('Added: ${result.added.join(', ')}. Switch to ${result.added.length == 1 ? 'it' : 'them'} from the profile menu.'),
            if (c.profiles.on && c.profiles.current != null) Text('Using HomeTunes now: ${c.profiles.current!.name}.'),
            if (result.missingFolders.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Text('These folders aren\'t on this device (a USB drive that isn\'t plugged in, or another '
                  'computer\'s), so they weren\'t added. Add them again in Settings › Folders & scanning:'),
              for (final f in result.missingFolders) Text('• $f', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
            ],
            if (result.hasServers) ...[
              const SizedBox(height: 12),
              const Text('Server passwords are never in a backup: enter them under Settings › Servers.'),
            ],
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// "25 Sep 2026" style date for the restore dialog.
  static String _date(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  /// Nicer name for the platform the backup was made on.
  static String _os(String os) => switch (os) {
        'windows' => 'Windows',
        'android' => 'Android',
        'macos' => 'macOS',
        'linux' => 'Linux',
        'ios' => 'iOS',
        _ => os,
      };

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryModel>();
    final busy = _working || lib.busy;
    return SettingsPageList(
      intro: 'Save HomeTunes to one file, to restore later or move to another device. Choose either everything on this device '
            '(every profile with its picture and PIN, folders, servers and sign-ins, the library, covers and settings) or just one '
            'profile (its playlists, likes, edits, places in books and videos, bookmarks, settings and server sign-ins). '
            'Passwords are never saved in a backup.',
      children: [
      SettingTarget('backup-covers', child: SwitchListTile(
        title: const Text('Include cover images from music files'),
        subtitle: const Text('Makes the file bigger; without them they\'re re-read from your music. '
            'Covers you chose or found online are always included.'),
        value: _includeCoverCache,
        onChanged: busy ? null : (v) => setState(() => _includeCoverCache = v),
      )),
      // 0.1.21 (security review #6): the server password is never put in a backup (it would be
      // plain text in the file), so it's typed in again after restoring on another device.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SettingTarget('backup-export', child: FilledButton.icon(
            icon: _working
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.upload_file),
            label: const Text('Export backup…'),
            onPressed: busy ? null : _export,
          )),
          SettingTarget('backup-import', child: OutlinedButton.icon(
            icon: const Icon(Icons.download),
            label: const Text('Import backup…'),
            onPressed: busy ? null : _import,
          )),
        ]),
      ),
      ],
    );
  }
}

// Settings › Servers (redesigned in 0.1.46): your servers for music, audiobooks and videos.
//
// "Add a server" (or "Add a … server" under a section) asks for the kind of server, a name, its
// address and sign-in, and what it's used for; "Test connection" checks it's there and what it
// is. Each section (Music, Audiobooks, Videos) lists the servers that can hold that kind, each
// with a switch to use it for that kind and a ⋮ menu (Edit, Test connection, Sync now, Make this
// the main music server, Remove). A server that holds all three kinds shows in all three.
//
// Music and audiobooks stream from one Subsonic server at a time: that's the main music server,
// kept by LibraryModel (connect, sync, forget, the password in protected storage, asking before
// plain http). Since 0.2.1 Jellyfin servers switched on for Videos are read into the Videos tab
// by ServerVideosModel (state/server_videos.dart), and since 0.2.7 Audiobookshelf servers switched
// on for Audiobooks are read into the Books tab by ServerBooksModel (state/server_books.dart):
// their card says how that went, and its ⋮ menu has Sync now, Libraries… and Sign out on this
// device (both are ServerReaders, state/server_reader.dart). The others are saved and tested by
// ServersModel (state/servers_model.dart) and used as soon as their kind of server is supported.
// The list at the bottom says which kinds work now.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/jellyfin_client.dart' show JellyfinView;
import '../../../services/server_finder.dart' show FoundServer;
import '../../../services/subsonic_client.dart';
import '../../../state/settings/settings_groups.dart' as prefs;
import '../../../state/device_setup.dart';
import '../../../state/jellyfin_code_sign_in.dart';
import '../../../state/library_model.dart';
import '../../../state/profiles_model.dart' show Profile;
import '../../../state/server_books.dart';
import '../../../state/server_comics.dart';
import '../../../state/server_music.dart';
import '../../../state/server_playlists.dart';
import '../../../state/server_reader.dart';
import '../../../state/server_videos.dart';
import '../../../state/servers_model.dart';
import '../../../state/video_library_model.dart';
import '../../nav.dart';
import '../../profiles/profile_pin.dart' show askProfilePin;
import '../../profiles/profile_ui.dart' show ProfileAvatar, profilesOf;
import '../../theme.dart';
import 'settings_widgets.dart';
import '../../tv/tv_focus.dart' show tvModeOf;
import '../../tv/tv_keyboard.dart' show TvTextField;

part 'servers/code_sign_in_dialogs.dart';
part 'servers/device_setup_dialogs.dart';
part 'servers/server_dialog.dart';
part 'servers/server_playlists_dialog.dart';
part 'servers/jellyfin_libraries_dialog.dart';

/// An icon for each kind of server.
IconData serverIcon(ServerType t) => switch (t) {
  ServerType.subsonic => Icons.dns_outlined,
  ServerType.jellyfin => Icons.live_tv_outlined,
  ServerType.plex => Icons.play_circle_outline,
  ServerType.emby => Icons.tv_outlined,
  ServerType.audiobookshelf => Icons.menu_book_outlined,
  ServerType.hometunes => Icons.home_outlined,
};

/// Settings › Servers.
class ServerSettings extends StatefulWidget {
  const ServerSettings({super.key});

  @override
  State<ServerSettings> createState() => ServerSettingsState();
}

class ServerSettingsState extends State<ServerSettings> {
  // Used when the app didn't provide one (some tests build Settings pages on their own).
  ServersModel? _fallback;

  ServersModel _servers(BuildContext context) =>
      Provider.of<ServersModel?>(context) ??
      (_fallback ??= ServersModel(context.read<LibraryModel>().storage, context.read<LibraryModel>()));

  @override
  void dispose() {
    _fallback?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryModel>();
    final servers = _servers(context);
    return ListenableBuilder(
      listenable: servers,
      builder: (context, _) => SettingsPageList(
        intro:
            'Stream from your own servers as well as playing your own files. A server can hold music, '
            'audiobooks and videos, and you can add as many as you like.',
        children: [
          SettingTarget(
            'add-server',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  FilledButton.icon(
                    key: const ValueKey('add-server'),
                    icon: const Icon(Icons.add),
                    label: const Text('Add a server'),
                    onPressed: () => showServerDialog(context, servers),
                  ),
                  const SizedBox(width: 16),
                  if (lib.status != null)
                    Expanded(
                      child: Text(lib.status!, style: TextStyle(color: AppColors.textDim, fontSize: 13)),
                    ),
                ],
              ),
            ),
          ),
          // Setting up one device from another (0.2.36).
          SettingTarget(
            'setup-from-device',
            child: ListTile(
              key: const ValueKey('setup-from-device'),
              leading: const Icon(Icons.download_done_outlined),
              title: const Text('Set up from another device'),
              subtitle: const Text('This is a new device: get your servers and profiles from one that\'s already signed in.'),
              onTap: () => unawaited(showSetUpFromAnother(context, servers)),
            ),
          ),
          SettingTarget(
            'setup-new-device',
            child: ListTile(
              key: const ValueKey('setup-new-device'),
              leading: const Icon(Icons.devices_other),
              title: const Text('Set up a new device'),
              subtitle: const Text('Send this device\'s servers and profiles to a new one, without typing passwords there.'),
              onTap: () => unawaited(showSetUpNewDevice(context, servers)),
            ),
          ),
          if (lib.error != null && lib.error!.toLowerCase().contains('server'))
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: _StatusLine(lib.error!, ok: false)),
          SettingTarget(
            'server',
            child: _ServerSection(kind: MediaKind.music, servers: servers),
          ),
          SettingTarget(
            'server-books',
            child: _ServerSection(kind: MediaKind.audiobooks, servers: servers),
          ),
          SettingTarget(
            'video-server',
            child: _ServerSection(kind: MediaKind.videos, servers: servers),
          ),
          // The Digital Books tab (24 Dec 2026), which the TV hasn't got.
          if (!tvModeOf(context))
            SettingTarget(
              'comics-server',
              child: _ServerSection(kind: MediaKind.comics, servers: servers),
            ),
          // 0.2.18: when the servers are read (the user, 15 Nov 2026).
          _SyncSection(sync: lib.settings.server),
          // Downloads and temporary copies have their own page since 0.2.8 (Settings › Downloads).
          SettingTarget(
            'server-downloads',
            child: ListTile(
              key: const ValueKey('server-downloads'),
              leading: const Icon(Icons.download_for_offline_outlined),
              title: const Text('Downloads and temporary copies'),
              subtitle: const Text('Now on their own page: Settings › Downloads'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.read<AppNav>().openSettings('downloads'),
            ),
          ),
          const _ServerTypesNote(),
        ],
      ),
    );
  }
}

/// When the servers are read (0.2.18): how often, when HomeTunes opens, waiting while a video
/// plays, Wi-Fi only. This device's own choices. Sync now on a server's card always reads it.
class _SyncSection extends StatelessWidget {
  const _SyncSection({required this.sync});
  final prefs.ServerSettings sync;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: sync,
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SettingsGroupTitle('When to read the servers',
              'How often HomeTunes looks for new and changed videos and audiobooks on your servers. '
              'Sync now on a server\'s card reads it straight away.'),
          SettingTarget(
            'sync-every',
            child: ChoiceTile<int>(
              title: 'Read the servers',
              subtitle: 'While HomeTunes is open',
              value: sync.syncEveryMinutes,
              options: prefs.ServerSettings.syncChoices,
              label: prefs.ServerSettings.syncLabel,
              onChanged: (v) => sync.setSync(everyMinutes: v),
            ),
          ),
          SettingTarget(
            'sync-on-open',
            child: SwitchListTile(
              title: const Text('Read when HomeTunes opens'),
              subtitle: const Text('Not if they were read a little while ago (within the time above).'),
              value: sync.syncOnOpen,
              onChanged: (v) => sync.setSync(onOpen: v),
            ),
          ),
          SettingTarget(
            'sync-pause-watching',
            child: SwitchListTile(
              title: const Text('Wait while a video plays'),
              subtitle: const Text('A read that finds something new can make a TV stutter for a moment.'),
              value: sync.syncPauseWatching,
              onChanged: (v) => sync.setSync(pauseWatching: v),
            ),
          ),
          SettingTarget(
            'sync-wifi-only',
            child: SwitchListTile(
              title: const Text('Only on Wi-Fi'),
              subtitle: Text(Platform.isAndroid
                  ? 'Not over mobile data. Sync now still reads straight away.'
                  : 'Only changes anything on a phone or TV.'),
              value: sync.syncWifiOnly,
              onChanged: Platform.isAndroid ? (v) => sync.setSync(wifiOnly: v) : null,
            ),
          ),
        ]),
      );
}

/// One section: "Music", "Audiobooks", "Videos" or "Digital Books", its servers and an "Add a … server" button.
class _ServerSection extends StatelessWidget {
  final MediaKind kind;
  final ServersModel servers;
  const _ServerSection({required this.kind, required this.servers});

  @override
  Widget build(BuildContext context) {
    final all = servers.serversFor(kind);
    // On a TV, a server that can't play this kind yet isn't listed under it (0.2.5): the one
    // Jellyfin server showed three times, twice switched on but "Coming later".
    final list = tvModeOf(context) ? [for (final s in all) if (s.type.playsKind(kind) || s.type.streams) s] : all;
    // "music", "audiobook", "video": for "No video servers yet." and "Add a video server".
    final noun = switch (kind) {
      MediaKind.music => 'music',
      MediaKind.audiobooks => 'audiobook',
      MediaKind.videos => 'video',
      MediaKind.comics => 'manga and comics',
    };
    final subtitle = switch (kind) {
      MediaKind.music => 'Servers your music can stream from.',
      MediaKind.audiobooks => 'Servers your audiobooks can stream from. Their books show in the Books tab.',
      MediaKind.videos => 'Servers your videos can stream from.',
      MediaKind.comics => 'Servers with a library of books. Their CBZ and CBR files show in the Digital Books tab.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsGroupTitle(kind.label, subtitle),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(
              all.isEmpty ? 'No $noun servers yet.' : '${kind == MediaKind.comics ? 'Showing' : 'Playing'} ${kind.lower} from ${all.first.type.label} servers is coming in a later update.',
              style: TextStyle(color: AppColors.textDim),
            ),
          ),
        for (final s in list) _ServerCard(server: s, kind: kind, servers: servers),
        if (kind == MediaKind.videos && list.isNotEmpty) const _ShareCollections(),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
          child: TextButton.icon(
            key: ValueKey('add-${kind.name}-server'),
            icon: const Icon(Icons.add, size: 18),
            label: Text('Add ${kind == MediaKind.audiobooks ? 'an' : 'a'} $noun server'),
            onPressed: () => showServerDialog(context, servers, forKind: kind),
          ),
        ),
      ],
    );
  }
}

/// "Share film collections through Jellyfin" (9 Nov 2026; docs/ai-context/
/// 09_COLLECTION_SHARING_PLAN.md), and how it's going with each server.
class _ShareCollections extends StatelessWidget {
  const _ShareCollections();

  @override
  Widget build(BuildContext context) {
    final videos = context.watch<VideoLibraryModel?>();
    if (videos == null) return const SizedBox.shrink();
    return SettingTarget(
      'share-collections',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SwitchListTile(
          key: const ValueKey('share-collections'),
          secondary: const Icon(Icons.cloud_sync_outlined),
          title: const Text('Share film collections through Jellyfin'),
          subtitle: const Text('Your film collections show on every device signed in to the same Jellyfin server, '
              'and changes made on one show on the others.'),
          value: videos.shareGroups,
          onChanged: videos.setShareGroups,
        ),
        if (videos.shareGroups)
          for (final e in videos.sharing.entries)
            Padding(
              padding: const EdgeInsets.fromLTRB(72, 0, 16, 6),
              child: _StatusLine(
                e.value.problem ??
                    '${e.value.server}: ${e.value.shared == 1 ? '1 shared collection' : '${e.value.shared} shared collections'}',
                ok: e.value.problem == null,
              ),
            ),
      ]),
    );
  }
}

/// A server in a section: what it is, how it's doing, a switch to use it for this kind, and a
/// menu.
class _ServerCard extends StatelessWidget {
  final ServerEntry server;
  final MediaKind kind;
  final ServersModel servers;
  const _ServerCard({required this.server, required this.kind, required this.servers});

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryModel>();
    // What reads this server into a tab: Jellyfin's videos (0.2.1), Audiobookshelf's audiobooks
    // (0.2.7). Absent in tests that build the page on its own.
    final reader = _readerFor(context, server, kind);
    final s = server;
    final accent = Theme.of(context).colorScheme.primary;
    // For the main server, "in use" follows LibraryModel's switches.
    final inUse = s.isMain
        ? (kind == MediaKind.music ? lib.serverEnabled : lib.serverEnabled && lib.serverBooks)
        : s.uses.contains(kind);
    final String status;
    bool? ok;
    if (s.isMain) {
      if (!lib.serverEnabled) {
        status = 'Switched off: its music and audiobooks are hidden.';
      } else if (kind == MediaKind.music) {
        status = 'Connected · ${servers.mainSongCount} songs';
        ok = true;
      } else {
        status = lib.serverBooks ? 'Connected · its audiobooks show in the Books tab' : 'Its audiobooks are left out';
        ok = lib.serverBooks;
      }
    } else if (reader != null && servers.split && s.username.trim().isEmpty) {
      // Profiles (phase 3): this person hasn't signed in to it yet, so nothing from it shows.
      status = 'Not signed in on your profile. Use ${s.type == ServerType.jellyfin ? 'Sign in with a code… or ' : ''}Edit… to sign in with your own user name; '
          'until then nothing from it shows for you.';
    } else if (reader != null) {
      // Signed in, how many, when it was last read.
      status = reader.statusFor(s);
      ok = reader.okFor(s);
    } else if (s.type.streams) {
      status =
          'Saved. One ${s.type.label} server can stream at a time for now: use "Make this the main music '
          'server" to switch to this one.';
    } else {
      status = 'Saved. ${kind == MediaKind.comics ? 'Showing' : 'Playing'} ${kind.lower} from ${s.type.label} servers is coming in a later update.';
    }
    final reads = reader != null && inUse;

    return Padding(
      key: ValueKey('server-${s.id}-${kind.name}'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Material(
        color: AppColors.surface,
        borderRadius: AppShape.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: accent.withValues(alpha: 0.18),
                child: Icon(serverIcon(s.type), color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(s.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                        if (s.isMain) _Tag('Main music server', color: accent),
                        if (servers.isMine(s)) _Tag('Just for you', color: accent),
                        if (!s.type.playsKind(kind)) const _Tag('Coming later'),
                      ],
                    ),
                    Text(
                      '${s.type.label} · ${s.url}${s.username.isEmpty ? '' : ' · ${s.username}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppColors.textDim, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    _StatusLine(status, ok: ok),
                    if (s.lastCheck != null) ...[
                      const SizedBox(height: 2),
                      _StatusLine('Last test: ${s.lastCheck}', ok: s.reachable),
                    ],
                  ],
                ),
              ),
              Switch(
                key: ValueKey('use-${s.id}-${kind.name}'),
                value: inUse,
                onChanged: s.isMain && lib.busy ? null : (on) => servers.setUse(s, kind, on),
              ),
              PopupMenuButton<String>(
                key: ValueKey('server-menu-${s.id}-${kind.name}'),
                tooltip: 'More',
                onSelected: (v) => _act(context, v),
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: _MenuRow(Icons.edit_outlined, 'Edit…'),
                  ),
                  const PopupMenuItem(
                    value: 'test',
                    child: _MenuRow(Icons.network_check, 'Test connection'),
                  ),
                  // Jellyfin's Quick Connect (0.2.35): this device's code, or another's.
                  if (s.type == ServerType.jellyfin && Provider.of<ServerVideosModel?>(context, listen: false) != null) ...[
                    const PopupMenuItem(
                      value: 'code',
                      child: _MenuRow(Icons.pin_outlined, 'Sign in with a code…'),
                    ),
                    if (s.username.trim().isNotEmpty)
                      const PopupMenuItem(
                        value: 'approve',
                        child: _MenuRow(Icons.devices_other, 'Approve a device…'),
                      ),
                  ],
                  if (s.isMain && lib.serverEnabled)
                    PopupMenuItem(
                      value: 'sync',
                      enabled: !lib.busy,
                      child: const _MenuRow(Icons.sync, 'Sync now'),
                    ),
                  if (reads) ...[
                    PopupMenuItem(
                      value: 'reader-sync',
                      enabled: !reader.isSyncing(s),
                      child: const _MenuRow(Icons.sync, 'Sync now'),
                    ),
                    PopupMenuItem(
                      value: 'libraries',
                      child: _MenuRow(kind == MediaKind.videos ? Icons.video_library_outlined : Icons.library_books_outlined, 'Libraries…'),
                    ),
                    // Which of its playlists are pulled (Part 8, 14 Dec 2026).
                    if (s.type == ServerType.jellyfin && kind != MediaKind.audiobooks && kind != MediaKind.comics && Provider.of<JellyfinPlaylists?>(context, listen: false) != null)
                      const PopupMenuItem(
                        value: 'playlists',
                        child: _MenuRow(Icons.playlist_add_check, 'Playlists…'),
                      ),
                    const PopupMenuItem(
                      value: 'sign-out',
                      child: _MenuRow(Icons.logout, 'Sign out on this device'),
                    ),
                  ],
                  if (!s.isMain && s.type == ServerType.subsonic)
                    const PopupMenuItem(
                      value: 'main',
                      child: _MenuRow(Icons.star_outline, 'Make this the main music server'),
                    ),
                  PopupMenuItem(
                    value: 'remove',
                    child: _MenuRow(Icons.delete_outline, s.isMain ? 'Forget this server' : 'Remove'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _act(BuildContext context, String action) async {
    final lib = context.read<LibraryModel>();
    final messenger = ScaffoldMessenger.of(context);
    switch (action) {
      case 'edit':
        await showServerDialog(context, servers, editing: server);
      case 'test':
        messenger.showSnackBar(
          SnackBar(content: Text('Testing ${server.name}…'), duration: const Duration(seconds: 2)),
        );
        final r = await servers.test(server);
        messenger.showSnackBar(SnackBar(content: Text(r.message)));
      case 'code':
        final model = Provider.of<ServerVideosModel?>(context, listen: false);
        if (model != null) await signInWithCode(context, servers, model, server);
      case 'approve':
        final model = Provider.of<ServerVideosModel?>(context, listen: false);
        if (model != null) await showApproveDevice(context, model, server);
      case 'sync':
        await lib.syncServer();
      case 'reader-sync':
        await _readerFor(context, server, kind, listen: false)?.sync(server);
      case 'libraries':
        // A Jellyfin server: its music and video libraries together, as a filter (Part 8).
        if (server.type == ServerType.jellyfin) {
          await showJellyfinLibraries(
            context,
            server,
            videos: Provider.of<ServerVideosModel?>(context, listen: false),
            music: Provider.of<JellyfinMusic?>(context, listen: false),
            comics: Provider.of<JellyfinComics?>(context, listen: false),
          );
          return;
        }
        final reader = _readerFor(context, server, kind, listen: false);
        if (reader != null) await showServerLibraries(context, reader, server);
      case 'playlists':
        final pl = Provider.of<JellyfinPlaylists?>(context, listen: false);
        if (pl != null) await showServerPlaylists(context, pl, server);
      case 'sign-out':
        await _readerFor(context, server, kind, listen: false)?.signOut(server);
      case 'main':
        var err = await servers.makeMain(server);
        if (err == LibraryModel.httpConsentNeeded && context.mounted) {
          err = await askPlainHttp(context)
              ? await servers.makeMain(server, allowPlainHttp: true)
              : 'Not switched. Set up https on the server, or connect over your home network or Tailscale.';
        }
        messenger.showSnackBar(SnackBar(content: Text(err ?? '${server.name} is now the main music server.')));
      case 'remove':
        final yes = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(server.isMain ? 'Forget ${server.name}?' : 'Remove ${server.name}?'),
            content: Text(
              server.isMain
                  ? 'Its music and audiobooks stop showing in HomeTunes, and its sign-in is forgotten. '
                        'Your own files aren\'t touched.'
                  : 'It\'s taken off this list and its sign-in is forgotten.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(server.isMain ? 'Forget' : 'Remove')),
            ],
          ),
        );
        if (yes == true) await servers.remove(server);
    }
  }
}

/// A server menu item's icon and words (0.2.5). It was a ListTile; with the TV's remote (which
/// lets anything that could be tapped take focus) the remote stopped on that inner row, and OK
/// pressed the row, which does nothing, instead of the menu item: no choice in the menu worked
/// on the TV. ExcludeFocus keeps the remote on the menu item itself.
class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => ExcludeFocus(child: ListTile(leading: Icon(icon), title: Text(label)));
}

/// A small rounded label: "Main music server", "Coming later".
class _Tag extends StatelessWidget {
  final String text;
  final Color? color;
  const _Tag(this.text, {this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.textDim;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: AppShape.circular(999)),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// A line of status with a coloured dot: green (fine), red (a problem) or none.
class _StatusLine extends StatelessWidget {
  final String text;
  final bool? ok;
  const _StatusLine(this.text, {this.ok});

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (ok != null)
        Padding(
          padding: const EdgeInsets.only(top: 5, right: 6),
          child: Icon(Icons.circle, size: 8, color: ok! ? Colors.greenAccent : Colors.redAccent),
        ),
      Expanded(
        child: Text(text, style: TextStyle(fontSize: 12, color: AppColors.textDim)),
      ),
    ],
  );
}

/// Which kinds of server work now, and which are coming.
class _ServerTypesNote extends StatelessWidget {
  const _ServerTypesNote();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SettingsGroupTitle('Kinds of server', 'What HomeTunes can play from now, and what\'s coming.'),
      for (final t in ServerType.values)
        ListTile(
          dense: true,
          leading: Icon(serverIcon(t)),
          title: Text(t.label),
          subtitle: Text('${t.about} Holds: ${[for (final k in t.can) k.lower].join(', ')}.'),
          trailing: Text(
            t.playsNow.isEmpty
                ? 'Coming later'
                : t.playsNow.length == t.can.length
                ? 'Works now'
                : '${[for (final k in t.playsNow) k.label].join(', ')} work now',
            style: TextStyle(color: t.playsNow.isNotEmpty ? Colors.greenAccent : AppColors.textDim, fontSize: 12),
          ),
        ),
    ],
  );
}

/// What reads [s] into the tab for [kind]: a Jellyfin server's videos (0.2.1), an Audiobookshelf
/// server's audiobooks (0.2.7); null for anything else (or when the app has none).
ServerReader? _readerFor(BuildContext context, ServerEntry s, MediaKind kind, {bool listen = true}) {
  if (s.isMain || !s.type.playsKind(kind)) return null;
  if (kind == MediaKind.videos && s.type == ServerType.jellyfin) return Provider.of<ServerVideosModel?>(context, listen: listen);
  // A Jellyfin server's music (Part 5, 12 Dec 2026).
  if (kind == MediaKind.music && s.type == ServerType.jellyfin) return Provider.of<JellyfinMusic?>(context, listen: listen);
  // Its manga and comics (24 Dec 2026).
  if (kind == MediaKind.comics && s.type == ServerType.jellyfin) return Provider.of<JellyfinComics?>(context, listen: listen);
  if (kind == MediaKind.audiobooks && s.type == ServerType.audiobookshelf) {
    return Provider.of<ServerBooksModel?>(context, listen: listen);
  }
  return null;
}

/// A server's libraries (Jellyfin's video libraries, 0.2.1; Audiobookshelf's book libraries,
/// 0.2.7), each with a box to show it in its tab or leave it out.
Future<void> showServerLibraries(BuildContext context, ServerReader model, ServerEntry server) =>
    showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: model,
        builder: (ctx, _) {
          final views = model.libraryChoicesOf(server);
          final kind = model.readsKind;
          final (what, tab) = switch (kind) {
            MediaKind.videos => ('video', 'videos out of the Videos tab'),
            MediaKind.music => ('music', 'songs out of your library'),
            MediaKind.audiobooks => ('book', 'books out of the Books tab'),
            MediaKind.comics => ('book', 'comics out of the Digital Books tab'),
          };
          return AlertDialog(
            title: Text('${server.name}: libraries'),
            content: SizedBox(
              width: settingsDialogWidth(context, 420),
              child: views.isEmpty
                  ? Text('No $what libraries found yet. Use Sync now to read the server.')
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Untick a library to leave its $tab.',
                          style: TextStyle(fontSize: 12, color: AppColors.textDim),
                        ),
                        const SizedBox(height: 8),
                        for (final v in views)
                          CheckboxListTile(
                            key: ValueKey('library-${v.id}'),
                            value: model.isLibraryShown(server, v.id),
                            title: Text(v.name),
                            onChanged: model.isSyncing(server) ? null : (on) => model.setLibraryShown(server, v.id, on ?? true),
                          ),
                      ],
                    ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
          );
        },
      ),
    );

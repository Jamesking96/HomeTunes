part of '../server_settings.dart';

// Settings › Servers › (a Jellyfin server) › Playlists… (Part 8 step 1, 14 Dec 2026): every
// playlist the signed-in account may see (its own and public ones), with a box to pull it into
// HomeTunes. The user (14 Dec): "choose via a filter system what playlists are pulled", new ones
// waiting until they're ticked. Search, Songs / Videos / New / Ticked chips, and Tick or Untick
// all the ones showing. Closing it clears the New marks.

/// Opens Playlists… for [server].
Future<void> showServerPlaylists(BuildContext context, JellyfinPlaylists model, ServerEntry server) async {
  await showDialog<void>(context: context, builder: (_) => ServerPlaylistsDialog(model: model, server: server));
  await model.markSeen(server);
}

class ServerPlaylistsDialog extends StatefulWidget {
  const ServerPlaylistsDialog({super.key, required this.model, required this.server});
  final JellyfinPlaylists model;
  final ServerEntry server;

  @override
  State<ServerPlaylistsDialog> createState() => _ServerPlaylistsDialogState();
}

class _ServerPlaylistsDialogState extends State<ServerPlaylistsDialog> {
  final _search = TextEditingController();
  final Set<PlaylistKind> _kinds = {};
  bool _newOnly = false;
  bool _tickedOnly = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ServerPlaylist> _showing(JellyfinPlaylists m, ServerEntry s) {
    final words = _search.text.trim().toLowerCase();
    return [
      for (final p in m.playlistsOf(s))
        if ((words.isEmpty || p.name.toLowerCase().contains(words)) &&
            (_kinds.isEmpty || _kinds.contains(p.kind)) &&
            (!_newOnly || m.isNew(s, p.id)) &&
            (!_tickedOnly || m.isChosen(s, p.id)))
          p,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final s = widget.server;
        final all = m.playlistsOf(s);
        final showing = _showing(m, s);
        final busy = m.isSyncing(s);
        final fresh = m.newCount(s), ticked = m.chosenCount(s);
        Widget chip(String label, bool on, ValueChanged<bool> onChanged, {Key? key}) => FilterChip(
              key: key,
              label: Text(label),
              selected: on,
              onSelected: onChanged,
            );
        return AlertDialog(
          title: Text('${s.name}: playlists'),
          content: SizedBox(
            width: settingsDialogWidth(context, 520),
            height: 520,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tick the playlists HomeTunes should show. Only ones ${s.username.isEmpty ? 'this account' : s.username} may see are '
                  'listed: their own, and ones made public on the server. Song playlists go to Library › Playlists, '
                  'video playlists to Videos.',
                  style: TextStyle(fontSize: 12, color: AppColors.textDim),
                ),
                const SizedBox(height: 4),
                _StatusLine(m.statusFor(s), ok: null),
                const SizedBox(height: 8),
                TvTextField(
                  field: TextField(
                    key: const ValueKey('playlist-search'),
                    controller: _search,
                    decoration: const InputDecoration(
                      labelText: 'Search playlists',
                      prefixIcon: Icon(Icons.search),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final k in const [PlaylistKind.songs, PlaylistKind.videos])
                      chip(k.label, _kinds.contains(k), (on) => setState(() => on ? _kinds.add(k) : _kinds.remove(k)),
                          key: ValueKey('playlist-kind-${k.name}')),
                    chip(fresh == 0 ? 'New' : 'New ($fresh)', _newOnly, (on) => setState(() => _newOnly = on),
                        key: const ValueKey('playlist-new')),
                    chip(ticked == 0 ? 'Ticked' : 'Ticked ($ticked)', _tickedOnly, (on) => setState(() => _tickedOnly = on),
                        key: const ValueKey('playlist-ticked')),
                  ],
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text('${showing.length} of ${all.length}', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
                    TextButton(
                      key: const ValueKey('playlist-tick-all'),
                      onPressed: showing.isEmpty ? null : () => m.setChosen(s, [for (final p in showing) p.id], true),
                      child: const Text('Tick all shown'),
                    ),
                    TextButton(
                      key: const ValueKey('playlist-untick-all'),
                      onPressed: showing.isEmpty ? null : () => m.setChosen(s, [for (final p in showing) p.id], false),
                      child: const Text('Untick all shown'),
                    ),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: all.isEmpty
                      ? Center(
                          child: Text(
                            busy ? 'Reading the server…' : 'No playlists found yet. Use Sync now to read the server.',
                            textAlign: TextAlign.center,
                          ),
                        )
                      : showing.isEmpty
                          ? const Center(child: Text('No playlists match.'))
                          : ListView.builder(
                              itemCount: showing.length,
                              itemBuilder: (context, i) {
                                final p = showing[i];
                                return CheckboxListTile(
                                  key: ValueKey('playlist-${p.id}'),
                                  value: m.isChosen(s, p.id),
                                  dense: true,
                                  secondary: Icon(switch (p.kind) {
                                    PlaylistKind.songs => Icons.queue_music,
                                    PlaylistKind.videos => Icons.video_library_outlined,
                                    PlaylistKind.mixed => Icons.playlist_play,
                                  }),
                                  title: Row(
                                    children: [
                                      Flexible(child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                      if (m.isNew(s, p.id)) ...[
                                        const SizedBox(width: 6),
                                        _Tag('New', color: Theme.of(context).colorScheme.primary),
                                      ],
                                    ],
                                  ),
                                  subtitle: Text(p.summary),
                                  onChanged: (on) => m.setChosen(s, [p.id], on ?? false),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('playlist-sync'),
              onPressed: busy ? null : () => m.sync(s),
              child: Text(busy ? 'Reading…' : 'Sync now'),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        );
      },
    );
  }
}

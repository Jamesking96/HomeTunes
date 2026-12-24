part of '../server_settings.dart';

// Settings › Servers › (a Jellyfin server) › Libraries… (Part 8, 14 Dec 2026). The user: "I also
// need filters from Jellyfin's Media Libraries", next to Playlists…. Every library the signed-in
// account may open (Jellyfin's /UserViews answers for that user only), music and video together,
// with search, a chip per kind (Films, TV shows, Music, Music videos, Home videos, Mixed), New and
// Ticked, and Tick / Untick all shown (one read of the server for the lot). A library made after
// the first read is left out and marked New until it's ticked; closing this clears the New marks.
// Books libraries are the Digital Books tab's (24 Dec 2026). Collections libraries aren't listed:
// collections are offered as suggestions in Videos.

typedef _Lib = ({JellyfinView view, MediaKind kind});

/// Opens Libraries… for Jellyfin server [server].
Future<void> showJellyfinLibraries(BuildContext context, ServerEntry server, {ServerVideosModel? videos, JellyfinMusic? music, JellyfinComics? comics}) async {
  await showDialog<void>(context: context, builder: (_) => JellyfinLibrariesDialog(server: server, videos: videos, music: music, comics: comics));
  await videos?.markLibrariesSeen(server);
  await music?.markLibrariesSeen(server);
  await comics?.markLibrariesSeen(server);
}

class JellyfinLibrariesDialog extends StatefulWidget {
  const JellyfinLibrariesDialog({super.key, required this.server, this.videos, this.music, this.comics});
  final ServerEntry server;
  final ServerVideosModel? videos;
  final JellyfinMusic? music;
  final JellyfinComics? comics;

  @override
  State<JellyfinLibrariesDialog> createState() => _JellyfinLibrariesDialogState();
}

class _JellyfinLibrariesDialogState extends State<JellyfinLibrariesDialog> {
  final _search = TextEditingController();
  final Set<String> _kinds = {};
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

  ServerEntry get _s => widget.server;

  List<_Lib> get _all => [
        for (final v in widget.music?.librariesOf(_s) ?? const <JellyfinView>[]) (view: v, kind: MediaKind.music),
        for (final v in widget.videos?.librariesOf(_s) ?? const <JellyfinView>[]) (view: v, kind: MediaKind.videos),
        for (final v in widget.comics?.librariesOf(_s) ?? const <JellyfinView>[]) (view: v, kind: MediaKind.comics),
      ]..sort((a, b) => a.view.name.toLowerCase().compareTo(b.view.name.toLowerCase()));

  bool _shown(_Lib l) => switch (l.kind) {
        MediaKind.music => widget.music!.isLibraryShown(_s, l.view.id),
        MediaKind.comics => widget.comics!.isLibraryShown(_s, l.view.id),
        _ => widget.videos!.isLibraryShown(_s, l.view.id),
      };
  bool _isNew(_Lib l) => switch (l.kind) {
        MediaKind.music => widget.music!.isLibraryNew(_s, l.view.id),
        MediaKind.comics => widget.comics!.isLibraryNew(_s, l.view.id),
        _ => widget.videos!.isLibraryNew(_s, l.view.id),
      };

  Future<void> _set(Iterable<_Lib> libs, bool on) async {
    List<String> of(MediaKind k) => [for (final l in libs) if (l.kind == k) l.view.id];
    final music = of(MediaKind.music), video = of(MediaKind.videos), comics = of(MediaKind.comics);
    await Future.wait([
      if (music.isNotEmpty) widget.music!.setLibrariesShown(_s, music, on),
      if (video.isNotEmpty) widget.videos!.setLibrariesShown(_s, video, on),
      if (comics.isNotEmpty) widget.comics!.setLibrariesShown(_s, comics, on),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([?widget.videos, ?widget.music, ?widget.comics]),
      builder: (context, _) {
        final all = _all;
        final words = _search.text.trim().toLowerCase();
        final showing = [
          for (final l in all)
            if ((words.isEmpty || l.view.name.toLowerCase().contains(words)) &&
                (_kinds.isEmpty || _kinds.contains(l.view.kindLabel)) &&
                (!_newOnly || _isNew(l)) &&
                (!_tickedOnly || _shown(l)))
              l,
        ];
        final kinds = {for (final l in all) l.view.kindLabel}.toList()..sort();
        final fresh = all.where(_isNew).length, ticked = all.where(_shown).length;
        final busy = widget.videos?.isSyncing(_s) ?? false;
        Widget chip(String label, bool on, ValueChanged<bool> onChanged, Key key) =>
            FilterChip(key: key, label: Text(label), selected: on, onSelected: onChanged);
        return AlertDialog(
          title: Text('${_s.name}: libraries'),
          content: SizedBox(
            width: settingsDialogWidth(context, 520),
            height: 480,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tick the libraries HomeTunes should read. Only ones ${_s.username.isEmpty ? 'this account' : _s.username} may '
                  'open are listed. A library added to the server later waits here, marked New, until you tick it.',
                  style: TextStyle(fontSize: 12, color: AppColors.textDim),
                ),
                const SizedBox(height: 8),
                TvTextField(
                  field: TextField(
                    key: const ValueKey('library-search'),
                    controller: _search,
                    decoration: const InputDecoration(labelText: 'Search libraries', prefixIcon: Icon(Icons.search), isDense: true),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final k in kinds)
                      chip(k, _kinds.contains(k), (on) => setState(() => on ? _kinds.add(k) : _kinds.remove(k)), ValueKey('library-kind-$k')),
                    chip(fresh == 0 ? 'New' : 'New ($fresh)', _newOnly, (on) => setState(() => _newOnly = on), const ValueKey('library-new')),
                    chip(ticked == 0 ? 'Ticked' : 'Ticked ($ticked)', _tickedOnly, (on) => setState(() => _tickedOnly = on),
                        const ValueKey('library-ticked')),
                  ],
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    Text('${showing.length} of ${all.length}', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
                    TextButton(
                      key: const ValueKey('library-tick-all'),
                      onPressed: showing.isEmpty || busy ? null : () => _set(showing, true),
                      child: const Text('Tick all shown'),
                    ),
                    TextButton(
                      key: const ValueKey('library-untick-all'),
                      onPressed: showing.isEmpty || busy ? null : () => _set(showing, false),
                      child: const Text('Untick all shown'),
                    ),
                  ],
                ),
                const Divider(height: 1),
                Expanded(
                  child: all.isEmpty
                      ? Center(
                          child: Text(busy ? 'Reading the server…' : 'No libraries found yet. Use Sync now to read the server.',
                              textAlign: TextAlign.center))
                      : showing.isEmpty
                          ? const Center(child: Text('No libraries match.'))
                          : ListView(
                              children: [
                                for (final l in showing)
                                  CheckboxListTile(
                                    key: ValueKey('library-${l.view.id}'),
                                    value: _shown(l),
                                    dense: true,
                                    secondary: Icon(switch (l.kind) {
                                      MediaKind.music => Icons.library_music_outlined,
                                      MediaKind.comics => Icons.collections_bookmark_outlined,
                                      _ => Icons.video_library_outlined,
                                    }),
                                    title: Row(
                                      children: [
                                        Flexible(child: Text(l.view.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                                        if (_isNew(l)) ...[
                                          const SizedBox(width: 6),
                                          _Tag('New', color: Theme.of(context).colorScheme.primary),
                                        ],
                                      ],
                                    ),
                                    subtitle: Text([
                                      l.view.kindLabel,
                                      switch (l.kind) {
                                        MediaKind.music => 'your music library',
                                        MediaKind.comics => 'the Digital Books tab',
                                        _ => 'the Videos tab',
                                      },
                                      if (!_s.uses.contains(l.kind)) '${l.kind.label} is switched off for this server',
                                    ].join(' · ')),
                                    onChanged: busy ? null : (on) => _set([l], on ?? false),
                                  ),
                              ],
                            ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              key: const ValueKey('library-sync'),
              onPressed: busy || widget.videos == null ? null : () => widget.videos!.sync(_s),
              child: Text(busy ? 'Reading…' : 'Sync now'),
            ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        );
      },
    );
  }
}

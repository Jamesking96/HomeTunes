// Settings › Online lookups: the on/off switches for the only times HomeTunes goes online
// on its own (apart from its servers): covers and song details from MusicBrainz / Cover Art
// Archive, lyrics from LRCLIB, video pictures, and video genres (4 Nov 2026). Each switch saves straight to LibraryModel (settings.json).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/library_model.dart';
import '../../../state/video_library_model.dart';
import 'settings_widgets.dart';
import '../../../state/settings/settings_groups.dart' as prefs;

/// Settings › Online lookups: the switches for everything that looks things up online.
class OnlineLookupSettings extends StatelessWidget {
  const OnlineLookupSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryModel>();
    final online = context.watch<prefs.OnlineSettings>();
    return SettingsPageList(
      intro: 'HomeTunes only goes online for these when they\'re switched on. Nothing about your files is '
          'sent apart from the names shown below.',
      children: [
      SettingTarget('online-covers', child: SwitchListTile(
        title: const Text('Find missing covers online'),
        subtitle: const Text(
          'Offer to look up album covers on MusicBrainz / Cover Art Archive when a song or album '
          'has an artist or album name. Only the artist, album and song names are sent.',
        ),
        value: online.onlineCovers,
        onChanged: lib.setOnlineCovers,
      )),
      SettingTarget('online-details', child: SwitchListTile(
        title: const Text('Find missing song details online'),
        subtitle: const Text(
          'Offer to look up year, artist, album, album artist, genre and track numbers on MusicBrainz, '
          'from the edit screen and on album pages with missing details.',
        ),
        value: online.onlineDetails,
        onChanged: lib.setOnlineDetails,
      )),
      SettingTarget('online-lyrics', child: SwitchListTile(
        title: const Text('Find lyrics online'),
        subtitle: const Text(
          'When you open the lyrics of a song that has none of its own, look them up on LRCLIB '
          '(lrclib.net). Only the title, artist, album and length are sent, and what\'s found is saved. '
          '"Find lyrics on LRCLIB" in a song\'s menu works either way.',
        ),
        value: online.onlineLyrics,
        onChanged: lib.setOnlineLyrics,
      )),
      SettingTarget('online-video-art', child: SwitchListTile(
        title: const Text('Find video pictures online'),
        subtitle: const Text(
          'Offer "Search online" when changing a video\'s picture or a collection\'s poster: posters, '
          'stills and banners from TVmaze, AniList and Wikipedia. Only the name you search for (and a '
          'season and episode number) is sent, and only when you search.',
        ),
        value: online.onlineVideoArt,
        onChanged: lib.setOnlineVideoArt,
      )),
      SettingTarget('online-video-genres', child: SwitchListTile(
        title: const Text('Find video genres online'),
        subtitle: const Text(
          'When a series or film has no genre in its files, its .nfo or on your server, look it up on '
          'TVmaze, AniList or iTunes. Only the collection\'s name (and year) is sent. Your own genres '
          'always win, and "Look up online" in Edit details works either way.',
        ),
        value: online.onlineVideoGenres,
        onChanged: lib.setOnlineVideoGenres,
      )),
      // Ratings (Part 7 step 4, 12 Dec 2026).
      SettingTarget('online-video-ratings', child: SwitchListTile(
        title: const Text('Find video ratings online'),
        subtitle: const Text(
          'When a film or show has no rating in its files, its .nfo or on your server, look it up: TVmaze '
          'for shows and AniList for anime (no key needed), and OMDb for films (IMDb score and Rotten '
          'Tomatoes %), with your OMDb key below. Only the name (and year) is sent. Your own ratings '
          'always win.',
        ),
        value: online.onlineVideoRatings,
        onChanged: lib.setOnlineVideoRatings,
      )),
      if (online.onlineVideoRatings) SettingTarget('online-omdb-key', child: const OmdbKeyBox()),
      ],
    );
  }
}

/// The user's OMDb key (free from omdbapi.com), kept in the system's protected storage, never in
/// settings.json or backups. Shown hidden; Save checks nothing, the next look-up does.
class OmdbKeyBox extends StatefulWidget {
  const OmdbKeyBox({super.key});

  @override
  State<OmdbKeyBox> createState() => _OmdbKeyBoxState();
}

class _OmdbKeyBoxState extends State<OmdbKeyBox> {
  final _box = TextEditingController();
  bool _hasKey = false;
  bool _saving = false;
  String? _saved;

  @override
  void initState() {
    super.initState();
    context.read<VideoLibraryModel>().omdbKey().then((k) {
      if (mounted) setState(() => _hasKey = (k ?? '').isNotEmpty);
    });
  }

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  Future<void> _save(String key) async {
    setState(() => _saving = true);
    await context.read<VideoLibraryModel>().setOmdbKey(key);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _hasKey = key.trim().isNotEmpty;
      _saved = key.trim().isEmpty ? 'Key removed' : 'Key saved';
      _box.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            key: const ValueKey('omdb-key'),
            controller: _box,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: 'OMDb key (for films)',
              hintText: _hasKey ? 'A key is saved; type a new one to change it' : 'Free from omdbapi.com',
              helperText: _saved ?? (_hasKey ? 'A key is saved on this device' : 'Without one, films aren\'t looked up'),
            ),
            onSubmitted: _saving ? null : _save,
          ),
        ),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: FilledButton(onPressed: _saving ? null : () => _save(_box.text), child: const Text('Save')),
        ),
        if (_hasKey)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 4),
            child: TextButton(onPressed: _saving ? null : () => _save(''), child: const Text('Remove')),
          ),
      ]),
    );
  }
}

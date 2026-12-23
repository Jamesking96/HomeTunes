// Videos (0.1.40): choosing a video's picture ("Change picture…") or a collection's poster
// ("Change poster…"), instead of the frame taken automatically a tenth of the way in:
//   - Choose an image file…     any picture on this computer / phone;
//   - Pick a frame…             a small player to scrub through the video (frame by frame too);
//   - Search online…            TVmaze, AniList and Wikipedia (services/video_art_search.dart),
//                               when Settings › Online lookups allows it;
//   - Use the automatic picture (only once one has been chosen).
// Before it's set, the picture can be moved and scaled under a frame the shape of where it will show
// (video_pictures/picture_framer.dart, 23 Dec 2026).
// Chosen pictures are shrunk to at most 1280 px wide and kept in art/video/custom/
// (VideoLibraryModel.setPicture / setPoster). The player page also has "Use this frame".
import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/video_item.dart';
import '../../services/video_art_search.dart';
import '../../services/video_thumbnails.dart' show shrinkToJpeg;
import '../../state/server_videos.dart';
import '../../state/video_library_model.dart';
import '../theme.dart';
import '../widgets/offline_warning.dart';
import '../widgets/picture_choice.dart';

import 'film_screen.dart' show PageBackdrop;
import 'video_pictures/frame_picker.dart';
import 'video_pictures/picture_framer.dart';
import '../../state/settings/settings_groups.dart' as prefs;
import '../tv/tv_keyboard.dart' show TvTextField;
export 'video_pictures/frame_picker.dart' show showFramePicker;
export 'video_pictures/picture_framer.dart' show showPictureFramer;

/// Chosen pictures are kept at most this wide.
const pictureWidth = 1280;

/// Makes a picture a sensible size (never bigger). Throws if it isn't a picture.
Future<List<int>> preparePicture(List<int> bytes) async {
  final small = await shrinkToJpeg(bytes, width: pictureWidth, quality: 88, onlyShrink: true);
  if (small == null) throw const FormatException('That isn\'t a picture HomeTunes can read');
  return small;
}

/// As it came, for the "Move and scale" step (which makes it a sensible size itself, so scaling in
/// stays sharp). Throws if it isn't a picture.
Future<List<int>> checkPicture(List<int> bytes) async {
  (await decodePicture(bytes, maxWidth: 64)).dispose();
  return bytes;
}

/// The "Move and scale" step for a poster: starts with [shape] if it has its own, else a tall frame
/// for a tall picture and the [usual] shape for a wide one.
Future<List<int>?> framePoster(BuildContext context, List<int> bytes,
    {required String title, PictureShape? shape, required PictureShape usual}) async {
  final size = await decodePicture(bytes, maxWidth: 64);
  final wide = size.width > size.height * 1.2;
  size.dispose();
  if (!context.mounted) return null;
  return showPictureFramer(context, bytes,
      title: title, aspect: (shape ?? (wide ? usual : PictureShape.tall)).aspect, shapes: true, allowSmaller: true, maxWidth: pictureWidth);
}

/// What to add to a Wikipedia search for this category, and whether to ask AniList first.
({String? hint, bool anime}) pictureSearchHints(String? category) {
  final c = (category ?? '').toLowerCase();
  if (c.contains('anime')) return (hint: 'anime', anime: true);
  if (c.contains('film') || c.contains('movie')) return (hint: 'film', anime: false);
  if (c == 'tv' || c.contains('series') || c.contains('show')) return (hint: 'TV series', anime: false);
  return (hint: null, anime: false);
}

/// Change picture… for one video.
Future<void> showVideoPictureOptions(BuildContext context, VideoItem v) async {
  final model = context.read<VideoLibraryModel>();
  final online = context.read<prefs.OnlineSettings>().onlineVideoArt;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final choice = await _askHow(context,
      title: 'Picture for "${v.title}"',
      frameLabel: 'Pick a frame from the video…',
      online: online,
      canReset: model.hasOwnPicture(v));
  if (choice == null || !context.mounted) return;
  if (choice == 'auto') {
    await model.setPicture(v, null);
    messenger?.showSnackBar(const SnackBar(content: Text('Back to the automatic picture')));
    return;
  }
  final page = Navigator.of(context).context; // (the card this came from may be redrawn meanwhile)
  final hints = pictureSearchHints(v.category);
  final chosen = await _getPicture(context, choice,
      frameOf: v,
      query: v.collection,
      season: v.season,
      episode: v.episode,
      hints: hints,
      forPoster: false);
  if (chosen == null || !page.mounted) return;
  final bytes = await showPictureFramer(page, chosen,
      title: 'Move and scale the picture', aspect: model.shapeOf(v).aspect, maxWidth: pictureWidth);
  if (bytes == null) return;
  await model.setPicture(v, bytes);
  messenger?.showSnackBar(SnackBar(content: Text('New picture for "${v.title}"')));
}

/// Change poster… for a collection.
Future<void> showCollectionPosterOptions(BuildContext context, VideoCollection c) => _collectionPicture(context, c);

/// Change background… for a film or show (23 Dec 2026): the wide picture behind the top of its page.
Future<void> showCollectionBackgroundOptions(BuildContext context, VideoCollection c) => _collectionPicture(context, c, background: true);

Future<void> _collectionPicture(BuildContext context, VideoCollection c, {bool background = false}) async {
  final what = background ? 'background' : 'poster';
  final model = context.read<VideoLibraryModel>();
  final online = context.read<prefs.OnlineSettings>().onlineVideoArt;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final jellyfin = background ? _servers(context) : null;
  final server = jellyfin?.backgroundServerOf(c)?.name;
  final frameOf = model.nextUp(c) ?? (c.main.isNotEmpty ? c.main.first : (c.videos.isNotEmpty ? c.videos.first : null));
  final choice = await _askHow(context,
      title: '${background ? 'Background' : 'Poster'} for "${c.name}"',
      frameLabel: frameOf == null ? null : 'Pick a frame from ${frameOf.episodeLabel ?? '"${frameOf.title}"'}…',
      online: online,
      canReset: background ? model.hasOwnBackdrop(c) : model.hasOwnPoster(c),
      sendTo: background && model.hasOwnBackdrop(c) ? server : null);
  if (choice == null || !context.mounted) return;
  if (choice == 'auto') {
    await (background ? model.setBackdrop(c, null) : model.setPoster(c, null));
    messenger?.showSnackBar(SnackBar(content: Text('Back to the automatic $what')));
    final problem = await jellyfin?.takeBackBackground(c);
    if (problem != null) _say(messenger, '$server still has the background you sent it. $problem');
    return;
  }
  if (choice == 'server') {
    final file = model.backdropFile(c);
    if (file == null) return;
    await _sendBackground(messenger, jellyfin!, c, await File(file).readAsBytes(), server!);
    return;
  }
  final page = Navigator.of(context).context; // (the card this came from may be redrawn meanwhile)
  final chosen = await _getPicture(context, choice,
      frameOf: frameOf, query: c.name, hints: pictureSearchHints(c.category), forPoster: !background);
  if (chosen == null || !page.mounted) return;
  List<int>? bytes, forServer;
  if (background) {
    final framed = await showBackgroundFramer(page, chosen,
        aspect: PageBackdrop.shapeIn(page), maxWidth: pictureWidth, server: server, send: jellyfin?.sendBackgrounds ?? false);
    if (framed != null && server != null) jellyfin!.sendBackgrounds = framed.send;
    bytes = framed?.bytes;
    forServer = framed?.forServer;
  } else {
    bytes = await framePoster(page, chosen,
          title: 'Move and scale the poster', shape: model.ownCollectionShapeOf(c), usual: model.collectionShapeOf(c));
  }
  if (bytes == null) return;
  // The collection may have been renamed meanwhile: find it again by one of its videos.
  final now = frameOf != null ? (model.collectionOf(model.byId(frameOf.id) ?? frameOf) ?? c) : c;
  await (background ? model.setBackdrop(now, bytes) : model.setPoster(now, bytes));
  messenger?.showSnackBar(SnackBar(content: Text('New $what for "${now.name}"')));
  if (forServer != null) await _sendBackground(messenger, jellyfin!, now, forServer, server!);
}

/// The Jellyfin servers' videos, or null when there are none on this device.
ServerVideosModel? _servers(BuildContext context) {
  try {
    return context.read<ServerVideosModel>();
  } catch (_) {
    return null;
  }
}

/// Sends a background to its Jellyfin server and says how it went.
Future<void> _sendBackground(
    ScaffoldMessengerState? messenger, ServerVideosModel jellyfin, VideoCollection c, List<int> bytes, String server) async {
  final problem = await jellyfin.sendBackground(c, bytes);
  _say(messenger, problem == null ? '$server uses the new background for "${c.name}" too' : '$server didn\'t take the background. $problem');
}

void _say(ScaffoldMessengerState? messenger, String text) => messenger
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text), duration: Duration(seconds: text.length > 80 ? 10 : 4)));

Future<String?> _askHow(BuildContext context,
        {required String title, required String? frameLabel, required bool online, required bool canReset, String? sendTo}) =>
    showPictureChoices(context, title: title, keyPrefix: 'picture', choices: [
      const PictureChoice('file', Icons.image_outlined, 'Choose an image file…', 'A picture you already have'),
      if (frameLabel != null)
        PictureChoice('frame', Icons.movie_filter_outlined, frameLabel, 'Scrub to the moment you want, frame by frame if you like'),
      PictureChoice('online', Icons.travel_explore, 'Search online…',
          online ? 'Posters and stills from TVmaze, AniList and Wikipedia' : 'Switched off in Settings › Online lookups',
          enabled: online),
      if (sendTo != null)
        PictureChoice('server', Icons.cloud_upload_outlined, 'Use this background on $sendTo too',
            'For everyone who uses the server, in Jellyfin and HomeTunes'),
      if (canReset) const PictureChoice('auto', Icons.restore, 'Use the automatic picture', 'Go back to what HomeTunes chose'),
    ]);

/// Gets the picture the chosen way; null if cancelled. Problems are shown, not thrown.
Future<List<int>?> _getPicture(
  BuildContext context,
  String how, {
  required VideoItem? frameOf,
  required String query,
  int? season,
  int? episode,
  required ({String? hint, bool anime}) hints,
  required bool forPoster,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    switch (how) {
      case 'file':
        final file = await FilePicker.pickFile(type: FileType.image, dialogTitle: 'Choose a picture');
        final path = file?.path;
        if (path == null) return null;
        return await checkPicture(await File(path).readAsBytes());
      case 'frame':
        if (frameOf == null) return null;
        return await showFramePicker(context, frameOf);
      case 'online':
        return await showPictureSearch(context,
            query: query, season: season, episode: episode, hint: hints.hint, anime: hints.anime, forPoster: forPoster, fullSize: true);
    }
  } catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text('Couldn\'t use that picture: ${e is FormatException ? e.message : e}')));
  }
  return null;
}

// ---------------------------------------------------------------------------------------------
// Pick a frame
// ---------------------------------------------------------------------------------------------

/// Searches TVmaze, AniList and Wikipedia for [query] and lets the user pick a picture, which is
/// downloaded and returned (null if cancelled), made a sensible size unless [fullSize] (it's about to
/// be moved and scaled). [search] can be replaced by tests.
Future<List<int>?> showPictureSearch(
  BuildContext context, {
  required String query,
  int? season,
  int? episode,
  String? hint,
  bool anime = false,
  bool forPoster = false,
  bool fullSize = false,
  VideoArtSearch? search,
}) async {
  // No internet: say so (0.1.50) instead of a search that can only fail.
  if (!await ensureOnline(context) || !context.mounted) return null;
  return showDialog<List<int>>(
    context: context,
    builder: (_) => _PictureSearch(
        query: query, season: season, episode: episode, hint: hint, anime: anime, forPoster: forPoster, fullSize: fullSize, search: search),
  );
}

class _PictureSearch extends StatefulWidget {
  final String query;
  final int? season, episode;
  final String? hint;
  final bool anime, forPoster, fullSize;
  final VideoArtSearch? search;
  const _PictureSearch(
      {required this.query, this.season, this.episode, this.hint, required this.anime, required this.forPoster, required this.fullSize, this.search});

  @override
  State<_PictureSearch> createState() => _PictureSearchState();
}

class _PictureSearchState extends State<_PictureSearch> {
  late final VideoArtSearch _search = widget.search ?? VideoArtSearch();
  late final _query = TextEditingController(text: widget.query);
  VideoArtResults? _results;
  bool _busy = false;
  String? _downloading;
  String? _problem;
  int _run = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void dispose() {
    _query.dispose();
    if (widget.search == null) _search.close();
    super.dispose();
  }

  Future<void> _find() async {
    final run = ++_run;
    setState(() {
      _busy = true;
      _problem = null;
    });
    // The typed name may no longer be the show's: only ask for the episode's still when unchanged.
    final same = _query.text.trim() == widget.query.trim();
    final r = await _search.search(_query.text,
        season: same ? widget.season : null,
        episode: same ? widget.episode : null,
        wikipediaHint: widget.hint,
        order: widget.anime ? const ['AniList', 'TVmaze', 'Wikipedia'] : VideoArtSearch.services);
    if (!mounted || run != _run) return;
    setState(() {
      _results = r;
      _busy = false;
    });
  }

  Future<void> _pick(VideoArtCandidate c) async {
    setState(() {
      _downloading = c.fullUrl;
      _problem = null;
    });
    try {
      final bytes = await _search.download(c);
      final picture = widget.fullSize ? await checkPicture(bytes) : await preparePicture(bytes);
      if (mounted) Navigator.of(context).pop(picture);
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = null;
          _problem = 'Couldn\'t get that picture: ${e is FormatException ? e.message : e}';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _results;
    // Posters first when choosing a collection's poster, wide pictures first for a video.
    final found = r == null
        ? const <VideoArtCandidate>[]
        : [...r.found.where((c) => c.tall == widget.forPoster), ...r.found.where((c) => c.tall != widget.forPoster)];
    return AlertDialog(
      title: const Text('Search online'),
      content: SizedBox(
        width: 780,
        height: 560,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: TvTextField(field: TextField(
                key: const ValueKey('picture-search-box'),
                controller: _query,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _find(),
                decoration: const InputDecoration(labelText: 'Name to search for'),
              )),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(tooltip: 'Search', icon: const Icon(Icons.search), onPressed: _busy ? null : _find),
          ]),
          const SizedBox(height: 8),
          if (_busy) const LinearProgressIndicator(),
          if (r != null && r.failed.isNotEmpty)
            Text('Couldn\'t reach ${r.failed.join(' or ')} just now.', style: TextStyle(color: AppColors.textDim, fontSize: 12)),
          if (_problem != null) Text(_problem!, style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
          const SizedBox(height: 4),
          Expanded(
            child: !_busy && r != null && found.isEmpty
                ? Center(child: Text('Nothing found. Try another name.', style: TextStyle(color: AppColors.textDim)))
                : GridView.extent(
                    maxCrossAxisExtent: 190,
                    childAspectRatio: 0.66,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    children: [
                      for (final c in found)
                        _ResultTile(
                          candidate: c,
                          busy: _downloading == c.fullUrl,
                          onTap: _downloading == null ? () => _pick(c) : null,
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          Text(
            'Pictures from TVmaze (CC BY-SA), AniList and Wikipedia. Film posters on Wikipedia are usually '
            'copyrighted: fine for your own library, not for sharing.',
            style: TextStyle(color: AppColors.textDim, fontSize: 11),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel'))],
    );
  }
}

class _ResultTile extends StatelessWidget {
  final VideoArtCandidate candidate;
  final bool busy;
  final VoidCallback? onTap;
  const _ResultTile({required this.candidate, required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = candidate;
    return Tooltip(
      message: '${c.title}\n${c.kind} from ${c.source}',
      child: InkWell(
        borderRadius: AppShape.circular(8),
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: ClipRRect(
              borderRadius: AppShape.circular(8),
              child: Container(
                color: AppColors.surface,
                child: Stack(fit: StackFit.expand, children: [
                  Image.network(
                    c.previewUrl,
                    fit: BoxFit.contain,
                    cacheWidth: 380,
                    headers: const {'User-Agent': VideoArtSearch.userAgent},
                    loadingBuilder: (_, child, progress) =>
                        progress == null ? child : const Center(child: CircularProgressIndicator(strokeWidth: 2)),
                    errorBuilder: (_, _, _) => Center(child: Icon(Icons.broken_image_outlined, color: AppColors.textDim)),
                  ),
                  if (busy)
                    const ColoredBox(color: Colors.black45, child: Center(child: CircularProgressIndicator())),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text('${c.kind} · ${c.source}', maxLines: 1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
          Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.textDim, fontSize: 11)),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------
// Picture shape (Edit details / Edit collection)
// ---------------------------------------------------------------------------------------------

/// Chooses a picture shape: "Usual" (null: whatever Settings › Videos says, [usual]), Wide,
/// Tall or Square. With [mixed] (several videos that differ) nothing is picked until the user
/// picks, and [onChanged] is only called then.
class PictureShapePicker extends StatelessWidget {
  final String title;
  final PictureShape? value;
  final PictureShape usual;
  final bool mixed;
  final ValueChanged<PictureShape?> onChanged;
  const PictureShapePicker(
      {super.key, required this.title, required this.value, required this.usual, required this.onChanged, this.mixed = false});

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: TextStyle(color: AppColors.textDim, fontSize: 12)),
      const SizedBox(height: 4),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<PictureShape?>(
          key: const ValueKey('picture-shape'),
          emptySelectionAllowed: mixed,
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: null, label: Text('Usual (${usual.label.toLowerCase()})')),
            // Words only, so all four fit across an editor.
            for (final s in PictureShape.values) ButtonSegment(value: s, label: Text(s.label), tooltip: s.label),
          ],
          selected: mixed ? const {} : {value},
          onSelectionChanged: (v) {
            if (v.isNotEmpty) onChanged(v.first);
          },
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------------------------
// How collection posters are drawn
// ---------------------------------------------------------------------------------------------

/// A collection's picture in a wide box: the whole picture, over a blurred, stretched copy of
/// itself (so a tall poster isn't cut down to its middle, and a wide one simply fills the box).
class PosterPicture extends StatelessWidget {
  final String? file;
  final IconData icon;
  const PosterPicture({super.key, required this.file, this.icon = Icons.video_library_outlined});

  @override
  Widget build(BuildContext context) {
    final f = file;
    final none = Center(child: Icon(icon, size: 40, color: AppColors.textDim));
    if (f == null) return Container(color: AppColors.surface, child: none);
    final image = FileImage(File(f));
    final provider = ResizeImage(image, width: 640, policy: ResizeImagePolicy.fit);
    return Container(
      color: AppColors.surface,
      child: Stack(fit: StackFit.expand, children: [
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Image(image: provider, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox.shrink()),
        ),
        const ColoredBox(color: Color(0x33000000)),
        Image(image: provider, fit: BoxFit.contain, errorBuilder: (_, _, _) => none),
      ]),
    );
  }
}

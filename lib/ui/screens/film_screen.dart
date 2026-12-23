// A film's own page (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 2).
//
// The user (10 Dec): "Having to click on a listed film to then have a small window open with the
// film listed like a TV episode can be confusing. Why can't it just open to the film or more like
// a details panel telling me more?" They chose a full film page.
//
// VideoCollectionScreen shows this in place of a show's page when the collection is a film
// (`opensAsFilm`: one film, or one film in parts), so every way of opening a film comes here: the
// Videos grids, a film collection's page, Favourites, Search, Home, quick links. It has:
//  * the film's wide picture behind its poster, name, year, length, category and genres;
//  * Play / Continue from 1:12:05, Start over, how far in and the time left, watched, favourite,
//    Details (its file), Edit details, Change poster and, for a server film, Get subtitles;
//  * its description, the film collections it's in (and Add to collection…), its subtitles, its
//    parts and its extras.
// The ⋮ is the film's usual menu (downloads, Keep offline, Copy title…).
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/video_item.dart';
import '../../state/video_filters.dart' show resumeAt;
import '../../state/video_groups.dart' show isFilm;
import '../../state/video_library_model.dart';
import '../nav.dart';
import '../theme.dart';
import '../widgets/download_ui.dart' show DownloadProgressOverlay;
import '../widgets/get_subtitles.dart';
import '../widgets/quick_links.dart';
import '../widgets/selectable_title.dart';
import '../widgets/video_card.dart' show VideoCard;
import '../widgets/video_languages_ui.dart';
import '../widgets/video_info_ui.dart';
import 'video_collection_screen.dart' show collectionLength, showCollectionMenu;
import 'video_details_screen.dart' show openVideoDetails;
import 'video_group_actions.dart' show showAddToGroup;
import 'video_pictures.dart' show PosterPicture, showCollectionBackgroundOptions, showCollectionPosterOptions;

/// The film's video to play now: the part in progress or next, else the first.
VideoItem filmVideo(VideoLibraryModel model, VideoCollection c) =>
    model.nextUp(c) ?? (c.main.isNotEmpty ? c.main.first : c.videos.first);

/// A film's page. [onEdit] opens Edit details (the page follows a new name).
class FilmPage extends StatelessWidget {
  const FilmPage({super.key, required this.film, required this.onEdit});
  final VideoCollection film;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final c = film;
    final main = c.main;
    final v = filmVideo(model, c);
    final poster = model.coverFile(c);
    final picture = main.isEmpty ? null : model.thumbFile(main.first);
    // Behind it: the background chosen, or in its folder or on its server (23 Dec 2026); else its
    // wide picture (a server film's own; a file's: a frame from it); else its poster, blurred.
    final own = model.backdropFile(c);
    final backdrop = own ?? picture ?? poster;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          QuickLinkButton(link: QuickLink(QuickLinkKind.collection, c.linkId, c.name)),
          Builder(
            builder: (context) => IconButton(
              key: const ValueKey('film-more'),
              tooltip: 'More',
              icon: const Icon(Icons.more_vert),
              onPressed: () {
                final box = context.findRenderObject() as RenderBox;
                showCollectionMenu(context, c, at: box.localToGlobal(box.size.center(Offset.zero)));
              },
            ),
          ),
        ],
      ),
      body: LayoutBuilder(builder: (context, box) {
        final wide = box.maxWidth >= 700;
        // A film's poster is tall, unless the user gave this film its own shape.
        final shape = model.ownCollectionShapeOf(c) ?? PictureShape.tall;
        final posterWidth = shape == PictureShape.wide ? 260.0 : 170.0;
        final heroHeight = wide ? 340.0 : 200.0;
        return ListView(key: const ValueKey('film-page'), padding: const EdgeInsets.only(bottom: 32), children: [
          SizedBox(
            height: heroHeight,
            child: Stack(fit: StackFit.expand, children: [
              PageBackdrop(file: backdrop, blur: own == null && picture == null),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.6),
                      Theme.of(context).scaffoldBackgroundColor,
                    ],
                    stops: const [0.3, 0.75, 1],
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 8,
                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  if (wide) ...[
                    ClipRRect(
                      borderRadius: AppShape.circular(8),
                      child: SizedBox(
                        width: posterWidth,
                        child: AspectRatio(
                          aspectRatio: shape.aspect,
                          child: DownloadProgressOverlay(
                              ids: [for (final x in c.videos) x.id], child: PosterPicture(file: poster, icon: Icons.movie_outlined)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                  ],
                  Expanded(child: _Title(film: c)),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Actions(film: c, video: v, onEdit: onEdit),
              ..._sections(context, model, c, v),
            ]),
          ),
        ]);
      }),
    );
  }

  List<Widget> _sections(BuildContext context, VideoLibraryModel model, VideoCollection c, VideoItem v) {
    final nav = context.read<AppNav>();
    final description = c.description ?? c.main.map((x) => x.description).whereType<String>().firstOrNull;
    final inGroups = isFilm(c) ? model.groups.of(c.key) : const [];
    final parts = c.main.length > 1 ? c.main : const <VideoItem>[];
    final extras = [for (final x in c.videos) if (x.extra) x];
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 24, bottom: 8),
          child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        );
    Widget cards(List<VideoItem> list) => Wrap(spacing: 4, runSpacing: 4, children: [
          for (final x in list) SizedBox(width: 240, child: VideoCard(key: ValueKey('film-video:${x.id}'), video: x)),
        ]);
    return [
      if (description != null) ...[
        const SizedBox(height: 16),
        ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: SelectableText(description)),
      ],
      // Tagline, cast and details (Part 7).
      ...videoInfoSections(context, model.collectionInfo(c), show: false),
      if (isFilm(c)) ...[
        heading('In your collections'),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final g in inGroups)
            ActionChip(
              key: ValueKey('film-group:${g.id}'),
              avatar: const Icon(Icons.collections_bookmark_outlined, size: 18),
              label: Text(g.name),
              onPressed: () => nav.openVideoGroup(g.id),
            ),
          ActionChip(
            key: const ValueKey('film-add-to-group'),
            avatar: const Icon(Icons.add, size: 18),
            label: Text(inGroups.isEmpty ? 'Add to a collection…' : 'Add to another…'),
            onPressed: () => showAddToGroup(context, [c]),
          ),
        ]),
      ],
      // Sound and subtitle languages (19 Dec 2026, Part 9; was the subtitles only).
      if (c.main.isNotEmpty) ...[
        heading('Languages'),
        VideoLanguagesSection(videos: c.main, what: 'parts'),
      ],
      if (parts.isNotEmpty) ...[heading('Parts'), cards(parts)],
      if (extras.isNotEmpty) ...[heading('Extras'), cards(extras)],
    ];
  }
}

/// The name, then year · length · category, then the genres.
class _Title extends StatelessWidget {
  const _Title({required this.film});
  final VideoCollection film;

  @override
  Widget build(BuildContext context) {
    final c = film;
    final length = c.main.fold(Duration.zero, (a, x) => a + x.duration);
    final facts = [
      if (c.year != null) '${c.year}',
      if (length > Duration.zero) collectionLength(length),
      if (c.main.length > 1) '${c.main.length} parts',
      ?c.category,
    ].join(' · ');
    final genres = c.genres;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      SelectableTitle(c.name, maxLines: 2, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      if (facts.isNotEmpty) Text(facts, key: const ValueKey('film-facts'), style: TextStyle(color: AppColors.textDim)),
      RatingsLine(info: context.watch<VideoLibraryModel>().collectionInfo(c)),
      if (genres.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final g in genres)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(border: Border.all(color: AppColors.divider), borderRadius: AppShape.circular(12)),
              child: Text(g, style: const TextStyle(fontSize: 12)),
            ),
        ]),
      ],
    ]);
  }
}

/// How far in, then the buttons.
class _Actions extends StatelessWidget {
  const _Actions({required this.film, required this.video, required this.onEdit});
  final VideoCollection film;
  final VideoItem video;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final nav = context.read<AppNav>();
    final c = film, v = video;
    final ids = [for (final x in c.main) x.id];
    final place = model.placeOf(v.id);
    final started = place?.inProgress ?? false;
    final watched = ids.isNotEmpty && ids.every((id) => model.placeOf(id)?.watched ?? false);
    final from = resumeAt(place, v.duration);
    final part = c.main.length > 1 ? ' part ${c.main.indexOf(v) + 1}' : '';
    final fav = model.isFavourite(c);
    final accent = Theme.of(context).colorScheme.primary;
    final getSubtitles = GetSubtitles.of(context, v.id);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (started && v.duration > Duration.zero) ...[
        SizedBox(
          width: 360,
          child: Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: AppShape.circular(2),
                child: LinearProgressIndicator(
                    key: const ValueKey('film-progress'), value: place!.progress(v.duration), minHeight: 4, color: accent),
              ),
            ),
            const SizedBox(width: 10),
            Text('${formatLong(v.duration - place.position)} left', style: TextStyle(color: AppColors.textDim)),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        FilledButton.icon(
          key: const ValueKey('film-play'),
          icon: const Icon(Icons.play_arrow),
          label: Text(started ? 'Continue$part from ${formatDuration(from)}' : (part.isEmpty || v == c.main.first ? 'Play' : 'Play$part')),
          onPressed: () => nav.openVideo(v),
        ),
        if (started || watched)
          OutlinedButton.icon(
            key: const ValueKey('film-start-over'),
            icon: const Icon(Icons.replay),
            label: const Text('Start over'),
            onPressed: () async {
              await model.setWatched(ids, false);
              if (c.main.isNotEmpty) nav.openVideo(c.main.first);
            },
          ),
        IconButton(
          key: const ValueKey('film-watched'),
          tooltip: watched ? 'Mark as not watched' : 'Mark as watched',
          icon: Icon(watched ? Icons.check_circle : Icons.check_circle_outline, color: watched ? accent : null),
          onPressed: () => model.setWatched(ids, !watched),
        ),
        IconButton(
          key: const ValueKey('film-favourite'),
          tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
          icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? accent : null),
          onPressed: () => model.setFavourite(c, !fav),
        ),
        IconButton(
          key: const ValueKey('film-details'),
          tooltip: 'Details: its file and where each detail comes from',
          icon: const Icon(Icons.info_outline),
          onPressed: () => openVideoDetails(context, v),
        ),
        OutlinedButton.icon(
            key: const ValueKey('film-edit'), icon: const Icon(Icons.edit_outlined), label: const Text('Edit details'), onPressed: onEdit),
        OutlinedButton.icon(
          icon: const Icon(Icons.image_outlined),
          label: const Text('Change poster'),
          onPressed: () => showCollectionPosterOptions(context, c),
        ),
        OutlinedButton.icon(
          key: const ValueKey('change-background'),
          icon: const Icon(Icons.wallpaper),
          label: const Text('Change background'),
          onPressed: () => showCollectionBackgroundOptions(context, c),
        ),
        if (getSubtitles != null)
          OutlinedButton.icon(
            key: const ValueKey('film-get-subtitles'),
            icon: const Icon(Icons.subtitles_outlined),
            label: const Text('Get subtitles'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                content: SizedBox(width: 420, child: GetSubtitlesSection(helper: getSubtitles)),
                actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
              ),
            ),
          ),
      ]),
    ]);
  }
}

/// The picture behind the top of the page, or the theme's surface when there's none (a film's
/// page, and a show's).
class PageBackdrop extends StatelessWidget {
  const PageBackdrop({super.key, required this.file, required this.blur});
  final String? file;
  final bool blur;

  // The size last drawn, and the window it was in.
  static Size? _drawn, _window;

  /// Its shape (width / height) in this window: what "Move and scale" frames a background with.
  /// Not drawn in this window yet (Change background… from a card's menu): worked out.
  static double shapeIn(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final d = _drawn;
    if (d != null && _window == window && d.height > 0) return d.aspectRatio;
    return window.width / (window.width >= 700 ? 340 : 200);
  }

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    return LayoutBuilder(builder: (context, box) {
      _drawn = box.biggest;
      _window = window;
      return _picture();
    });
  }

  Widget _picture() {
    final f = file;
    final none = Container(color: AppColors.surface);
    if (f == null) return none;
    final image = Image(
      image: ResizeImage(FileImage(File(f)), width: 1280, policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      errorBuilder: (_, _, _) => none,
    );
    return ClipRect(child: blur ? ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24), child: image) : image);
  }
}

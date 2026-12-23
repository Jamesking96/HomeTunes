// A show's own page (10 Dec 2026; plan: claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 6). Part of
// video_collection_screen.dart, which shows it for a show (`opensAsShow`).
//
// The user (10 Dec), after seeing the film page: "I think it would be good to do the same to the
// TV Shows too. Where each season is listed." Their answers: a season's episodes open below, on
// the same page; a show's card opens this page, like a film's; season posters come from the
// server's season pictures and from pictures in the season's folder.
//
// It has:
//  * the show's picture behind its poster, name, years, how many seasons and episodes, its
//    category, genres and how much is watched;
//  * Continue S2 E3 from 12:40 (or Play), Shuffle, watched, favourite, Details, Edit collection,
//    Change poster; ⋮ is the collection's usual menu, and the sidebar link is in the bar;
//  * its description and subtitles;
//  * a card per season (its own poster, else the show's; its title, how many episodes, a watched
//    bar), specials and extras as cards too. Picking one lists its episodes underneath, starting
//    with the season of the next episode to watch.
part of '../video_collection_screen.dart';

/// A show's page.
class _ShowPage extends StatefulWidget {
  const _ShowPage({super.key, required this.show, required this.onEdit});
  final VideoCollection show;
  final VoidCallback onEdit;

  @override
  State<_ShowPage> createState() => _ShowPageState();
}

class _ShowPageState extends State<_ShowPage> with _EpisodeSelection {
  /// The season picked (its heading; '' for a show with no headings). Null: the next episode's.
  String? _season;

  static String _keyOf(String? heading) => heading ?? '';

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final c = widget.show;
    final next = model.nextUp(c);
    final groups = c.groups;
    final picked = groups.where((g) => _keyOf(g.$1) == _season).firstOrNull ??
        groups.where((g) => next != null && g.$2.any((v) => v.id == next.id)).firstOrNull ??
        groups.first;
    final poster = model.coverFile(c);
    // The background chosen, or in the show's folder or on its server (23 Dec 2026); else a wide
    // picture from the show (the next episode's, else the first's), else its poster blurred.
    final still = model.backdropFile(c) ?? [?next, ...c.main].map(model.thumbFile).whereType<String>().firstOrNull;
    final order = [for (final (_, l) in groups) for (final x in l) x.id];
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          QuickLinkButton(link: QuickLink(QuickLinkKind.collection, c.linkId, c.name)),
          Builder(
            builder: (context) => IconButton(
              key: const ValueKey('show-more'),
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
      body: Column(children: [
        if (selectingVideos) selectionBar(c),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 700;
            final shape = model.ownCollectionShapeOf(c) ?? PictureShape.tall;
            return CustomScrollView(key: const ValueKey('show-page'), slivers: [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: wide ? 340.0 : 200.0,
                  child: Stack(fit: StackFit.expand, children: [
                    PageBackdrop(file: still ?? poster, blur: still == null),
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
                              width: shape == PictureShape.wide ? 260.0 : 170.0,
                              child: AspectRatio(
                                aspectRatio: shape.aspect,
                                child: DownloadProgressOverlay(
                                    ids: [for (final x in c.videos) x.id], child: _PlayablePoster(collection: c)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 20),
                        ],
                        Expanded(child: _ShowTitle(show: c)),
                      ]),
                    ),
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: _ShowActions(show: c, next: next, onEdit: widget.onEdit),
                ),
              ),
              ..._about(c),
              if (groups.length > 1 || groups.first.$1 != null)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
                    child: Text(groups.any((g) => g.$1?.startsWith('Season ') ?? false) ? 'Seasons' : 'Contents',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  ),
                ),
              if (groups.length > 1 || groups.first.$1 != null)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: _SeasonCard.height,
                    child: ListView(
                      key: const ValueKey('show-seasons'),
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final (h, list) in groups)
                          _SeasonCard(
                            show: c,
                            heading: h,
                            videos: list,
                            picked: identical(list, picked.$2),
                            hasNext: list.any((v) => v.id == next?.id),
                            onTap: () => setState(() => _season = _keyOf(h)),
                            onMenu: h == null ? null : (at) => headingMenu(at, c, h, list),
                          ),
                      ],
                    ),
                  ),
                ),
              SliverToBoxAdapter(child: _seasonHeading(c, picked.$1, picked.$2, next)),
              SliverFixedExtentList.builder(
                itemExtent: _VideoCollectionScreenState.rowExtent,
                itemCount: picked.$2.length,
                itemBuilder: (_, i) => episodeRow(picked.$2[i], next, () => order),
              ),
              // Cast and details (Part 7).
              if (model.collectionInfo(c) case final info? when !info.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: videoInfoSections(context, info, show: true, tagline: false)),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ]);
          }),
        ),
      ]),
    );
  }

  /// The description, and the sound and subtitle languages (19 Dec 2026, Part 9; was subtitles only).
  List<Widget> _about(VideoCollection c) {
    final description = c.description ?? c.main.map((x) => x.showPlot).whereType<String>().firstOrNull;
    return [
      if (description != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 900), child: SelectableText(description)),
          ),
        ),
      // The tagline (Part 7); the cast and details go after the episodes.
      if (context.read<VideoLibraryModel>().collectionInfo(c)?.tagline case final t?)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Text(t, key: const ValueKey('info-tagline'), style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 16)),
          ),
        ),
      SliverToBoxAdapter(
        child: VideoLanguagesSection(videos: c.main, padding: const EdgeInsets.fromLTRB(16, 16, 16, 0)),
      ),
    ];
  }

  /// Over the picked season's episodes: its name, shuffle, how much is watched and its menu.
  Widget _seasonHeading(VideoCollection c, String? heading, List<VideoItem> list, VideoItem? next) {
    final model = context.read<VideoLibraryModel>();
    final watched = list.where((v) => model.placeOf(v.id)?.watched ?? false).length;
    final s = heading == null ? null : seasonOfGroup(heading, list);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
      child: Row(children: [
        if (selectingVideos)
          Checkbox(
            key: ValueKey('season-tick:${heading ?? ''}'),
            tristate: true,
            value: seasonTicked(list),
            onChanged: (_) => tickSeason(list),
          ),
        Expanded(
          child: Text(
            '${heading == null ? 'Episodes' : model.groupLabel(c, heading, list)}  (${list.length})',
            key: const ValueKey('show-season-heading'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        if (s != null)
          IconButton(
            key: ValueKey('season-title:$heading'),
            tooltip: 'Season title',
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.edit_outlined, size: 18, color: AppColors.textDim),
            onPressed: () => showSeasonTitleDialog(context, c, s.season, s.sub),
          ),
        // A phone: the season's name gets the room (the card shows how much is watched).
        if (MediaQuery.sizeOf(context).width >= 600)
          Text(
            watched == 0 ? '' : (watched == list.length ? 'All watched' : '$watched of ${list.length} watched'),
            style: TextStyle(color: AppColors.textDim, fontSize: 12),
          ),
        if (list.length > 1)
          IconButton(
            key: ValueKey('season-shuffle:${heading ?? ''}'),
            tooltip: 'Shuffle ${heading ?? 'episodes'}',
            icon: Icon(Icons.shuffle, size: 20, color: AppColors.textDim),
            onPressed: () => playShuffled(context, c, heading: heading),
          ),
        if (heading != null)
          Builder(
            builder: (context) => IconButton(
              key: const ValueKey('show-season-more'),
              tooltip: 'Season options',
              icon: Icon(Icons.more_vert, color: AppColors.textDim),
              onPressed: () {
                final box = context.findRenderObject() as RenderBox;
                headingMenu(box.localToGlobal(box.size.center(Offset.zero)), c, heading, list);
              },
            ),
          ),
      ]),
    );
  }
}

/// The name, then years · seasons · episodes · category, then genres and how much is watched.
class _ShowTitle extends StatelessWidget {
  const _ShowTitle({required this.show});
  final VideoCollection show;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final c = show;
    final years = [for (final v in c.main) ?v.year]..sort();
    final seasons = {for (final v in c.main) if (v.season != null && v.season! > 0) v.seasonLabel};
    final episodes = c.main.length;
    final watched = model.watchedCount(c);
    final facts = [
      if (years.isNotEmpty) years.first == years.last ? '${years.first}' : '${years.first}–${years.last}',
      if (seasons.length > 1) '${seasons.length} seasons',
      '$episodes episode${episodes == 1 ? '' : 's'}',
      ?c.category,
    ].join(' · ');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      SelectableTitle(c.name, maxLines: 2, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
      Text(facts, key: const ValueKey('show-facts'), style: TextStyle(color: AppColors.textDim)),
      RatingsLine(info: model.collectionInfo(c)),
      Text(
        watched == 0 ? 'Not started' : (watched == episodes ? 'All watched' : '$watched of $episodes watched'),
        key: const ValueKey('show-watched'),
        style: TextStyle(color: AppColors.textDim),
      ),
      if (c.genres.isNotEmpty) ...[
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final g in c.genres)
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

/// Continue / Play and the rest of the buttons.
class _ShowActions extends StatelessWidget {
  const _ShowActions({required this.show, required this.next, required this.onEdit});
  final VideoCollection show;
  final VideoItem? next;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final nav = context.read<AppNav>();
    final c = show, v = next;
    final accent = Theme.of(context).colorScheme.primary;
    final fav = model.isFavourite(c);
    final allWatched = model.watchedCount(c) == c.main.length && c.main.isNotEmpty;
    final place = v == null ? null : model.placeOf(v.id);
    final started = place?.inProgress ?? false;
    final what = v == null ? '' : (v.episodeLabel ?? v.title);
    final label = v == null
        ? ''
        : started
            ? 'Continue $what from ${formatDuration(resumeAt(place, v.duration))}'
            : (model.watchedCount(c) == 0 ? 'Play' : 'Play $what');
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (v != null && started && v.duration > Duration.zero) ...[
        SizedBox(
          width: 360,
          child: Row(children: [
            Expanded(
              child: ClipRRect(
                borderRadius: AppShape.circular(2),
                child: LinearProgressIndicator(value: place!.progress(v.duration), minHeight: 4, color: accent),
              ),
            ),
            const SizedBox(width: 10),
            Text('${formatLong(v.duration - place.position)} left in $what', style: TextStyle(color: AppColors.textDim)),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (v != null)
          FilledButton.icon(
            key: const ValueKey('show-play'),
            icon: const Icon(Icons.play_arrow),
            label: Text(label),
            onPressed: () => nav.openVideo(v),
          ),
        if (c.videos.length > 1)
          OutlinedButton.icon(
            key: const ValueKey('collection-shuffle'),
            icon: const Icon(Icons.shuffle),
            label: const Text('Shuffle'),
            onPressed: () => playShuffled(context, c),
          ),
        if (c.videos.length > 1 && hasShuffleSeasons(c))
          IconButton(
            key: const ValueKey('collection-shuffle-seasons'),
            tooltip: 'Seasons in the shuffle',
            icon: const Icon(Icons.tune),
            onPressed: () => showShuffleSeasons(context, c),
          ),
        IconButton(
          key: const ValueKey('show-watched-all'),
          tooltip: allWatched ? 'Mark all as not watched' : 'Mark all as watched',
          icon: Icon(allWatched ? Icons.check_circle : Icons.check_circle_outline, color: allWatched ? accent : null),
          onPressed: () => model.setWatched([for (final x in c.main) x.id], !allWatched),
        ),
        IconButton(
          tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
          icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? accent : null),
          onPressed: () => model.setFavourite(c, !fav),
        ),
        IconButton(
          key: const ValueKey('collection-details'),
          tooltip: 'Details: where it comes from',
          icon: const Icon(Icons.info_outline),
          onPressed: () => openCollectionDetails(context, c),
        ),
        OutlinedButton.icon(icon: const Icon(Icons.edit_outlined), label: const Text('Edit collection'), onPressed: onEdit),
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
      ]),
    ]);
  }
}

/// A season (or Specials, Extras, a named part) as a card: its poster, title, how many episodes
/// and a watched bar. Tapping it lists its episodes under the cards.
class _SeasonCard extends StatelessWidget {
  const _SeasonCard({
    required this.show,
    required this.heading,
    required this.videos,
    required this.picked,
    required this.hasNext,
    required this.onTap,
    this.onMenu,
  });
  final VideoCollection show;
  final String? heading;
  final List<VideoItem> videos;
  final bool picked, hasNext;
  final VoidCallback onTap;
  final void Function(Offset at)? onMenu;

  static const width = 136.0;
  static const height = 276.0;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final accent = Theme.of(context).colorScheme.primary;
    final h = heading;
    final label = h == null ? 'Episodes' : model.groupLabel(show, h, videos);
    final watched = videos.where((v) => model.placeOf(v.id)?.watched ?? false).length;
    final extras = videos.every((v) => v.extra);
    final count = '${videos.length} ${extras ? (videos.length == 1 ? 'extra' : 'extras') : (videos.length == 1 ? 'episode' : 'episodes')}';
    final picture = model.seasonCoverFile(videos) ?? model.coverFile(show);
    Offset? pressedAt;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: SizedBox(
        width: width,
        child: GestureDetector(
          onSecondaryTapUp: onMenu == null ? null : (d) => onMenu!(d.globalPosition),
          child: InkWell(
            key: ValueKey('season-card:${h ?? ''}'),
            borderRadius: AppShape.circular(10),
            onTap: onTap,
            onTapDown: (d) => pressedAt = d.globalPosition,
            onLongPress: onMenu == null ? null : () => onMenu!(pressedAt ?? Offset.zero),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: AppShape.circular(10),
                border: Border.all(color: picked ? accent : Colors.transparent, width: 2),
                color: picked ? accent.withValues(alpha: 0.08) : null,
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(
                  borderRadius: AppShape.circular(6),
                  child: AspectRatio(
                    aspectRatio: PictureShape.tall.aspect,
                    child: Stack(fit: StackFit.expand, children: [
                      PosterPicture(file: picture, icon: extras ? Icons.video_library_outlined : Icons.tv_outlined),
                      Positioned(left: 0, right: 0, top: 0, child: DownloadProgressBar(ids: [for (final v in videos) v.id], height: 3)),
                      if (watched > 0)
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: LinearProgressIndicator(
                            value: watched / videos.length,
                            minHeight: 4,
                            color: accent,
                            backgroundColor: Colors.black54,
                          ),
                        ),
                      if (hasNext)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: CircleAvatar(radius: 13, backgroundColor: accent, child: const Icon(Icons.play_arrow, size: 18, color: Colors.white)),
                        ),
                    ]),
                  ),
                ),
                const SizedBox(height: 6),
                Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                Row(children: [
                  Flexible(
                    child: Text(count, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.textDim, fontSize: 12)),
                  ),
                  if (watched == videos.length && watched > 0) ...[
                    const SizedBox(width: 4),
                    Tooltip(message: 'All watched', child: Icon(Icons.check_circle, size: 14, color: accent)),
                  ],
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

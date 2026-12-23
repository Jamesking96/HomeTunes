// The TV's video collection page (0.2.0, step 3 of the TV interface): the poster, name, category /
// year / genre, how many videos and how many are watched, Play / Continue (the next one to watch),
// the heart, and the description; then, when it has seasons, a tab per season (Season 1, Specials,
// Extras…), and its videos as big rows with their picture and how far you got. OK plays a video;
// holding OK gives Play and Mark as watched. In TV mode AppNav opens this instead of the usual page.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/video_item.dart';
import '../../state/video_filters.dart' show resumeAt;
import '../../state/video_groups.dart' show isFilm, opensAsFilm, opensAsShow;
import '../../state/video_library_model.dart';
import '../nav.dart';
import '../screens/film_screen.dart' show filmVideo;
import '../screens/video_collection_screen.dart' show collectionLength;
import '../theme.dart';
import '../widgets/download_ui.dart' show DownloadProgressBar, DownloadProgressOverlay;
import '../widgets/video_info_ui.dart' show tvInfoLines;
import '../widgets/video_languages_ui.dart' show tvLanguageLines;
import 'tv_browse.dart';
import 'tv_detail.dart';
import 'tv_focus.dart' show TvBackRung, TvBackSteps;
import 'tv_items.dart';
import 'tv_nav.dart';
import 'tv_widgets.dart';

class TvCollectionPage extends StatefulWidget {
  const TvCollectionPage({super.key, required this.name, this.videoId});
  final String name;

  /// Opened at this video (0.2.8, "Go to …" in a video's options): its season, and it focused.
  final String? videoId;

  @override
  State<TvCollectionPage> createState() => _TvCollectionPageState();
}

class _TvCollectionPageState extends State<TvCollectionPage> {
  /// The season tab showing (null: the one with the next video to watch).
  int? _group;

  /// The season tabs (0.2.8: Back from the episodes comes here first).
  final _seasons = FocusNode(debugLabel: 'tv season tabs', skipTraversal: true, canRequestFocus: false);

  /// Where the page opened at [TvCollectionPage.videoId] (worked out once).
  int? _startAt;
  bool _started = false;

  @override
  void dispose() {
    _seasons.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final nav = context.read<AppNav>();
    final c = model.collectionNamed(widget.name);
    if (c == null) return const TvMissingPage(icon: Icons.video_library_outlined, title: 'This collection isn\'t in your videos any more');
    // A film has its own page (10 Dec 2026, media redesign Part 2).
    if (opensAsFilm(c)) return _TvFilmPage(film: c);
    final fav = model.isFavourite(c);
    final next = model.nextUp(c);
    final watched = model.watchedCount(c);
    final nextStarted = next != null && (model.placeOf(next.id)?.inProgress ?? false);
    final extras = c.videos.length - c.main.length;
    final shape = model.collectionShapeOf(c);

    final groups = c.groups;
    final labels = [for (final (h, list) in groups) h == null ? 'Videos' : model.groupLabel(c, h, list)];
    final withNext = next == null ? 0 : groups.indexWhere((g) => g.$2.any((v) => v.id == next.id));
    if (!_started) {
      _started = true;
      final id = widget.videoId;
      final at = id == null ? -1 : groups.indexWhere((g) => g.$2.any((v) => v.id == id));
      if (at >= 0) {
        _group = at;
        _startAt = groups[at].$2.indexWhere((v) => v.id == id);
      }
    }
    final group = (_group ?? (withNext < 0 ? 0 : withNext)).clamp(0, groups.isEmpty ? 0 : groups.length - 1);
    final videos = groups.isEmpty ? const <VideoItem>[] : groups[group].$2;

    // A show (10 Dec 2026, media redesign Part 6): the season showing has its own poster when it
    // has one; years, seasons and episodes, genres; Continue S2 E3 from 12:40; a watched button.
    final show = opensAsShow(c);
    final allWatched = watched == c.main.length && c.main.isNotEmpty;
    final years = [for (final v in c.main) ?v.year]..sort();
    final seasons = {for (final v in c.main) if (v.season != null && v.season! > 0) v.seasonLabel};
    final nextPlace = next == null ? null : model.placeOf(next.id);
    final play = next == null
        ? null
        : TvButton(
            key: const ValueKey('tv-page-play'),
            label: nextStarted
                ? (show
                    ? 'Continue ${next.episodeLabel ?? ''} from ${videoLengthOf(resumeAt(nextPlace, next.duration))}'.replaceAll('  ', ' ')
                    : 'Continue ${next.episodeLabel ?? ''}'.trim())
                : (watched == 0 ? 'Play' : 'Play ${next.episodeLabel ?? next.title}'),
            icon: Icons.play_arrow,
            primary: true,
            onPressed: () => nav.openVideo(next),
          );

    final page = TvDetailPage<VideoItem>(
      nav: 'show',
      itemHeight: 66,
      startAt: _startAt,
      header: TvDetailHeader(
        picture: DownloadProgressOverlay(
            ids: [for (final v in c.videos) v.id],
            child: tvFilePicture(
                (show && groups.length > 1 ? model.seasonCoverFile(videos) : null) ?? model.coverFile(c), Icons.video_library_outlined)),
        pictureWidth: show ? (model.ownCollectionShapeOf(c) == PictureShape.wide ? 240 : 130) : (shape == PictureShape.wide ? 240 : 130),
        aspectRatio: show ? (model.ownCollectionShapeOf(c) ?? PictureShape.tall).aspect : shape.aspect,
        kind: c.category ?? (show ? 'Show' : 'Collection'),
        title: c.name,
        lines: show
            ? [
                [
                  if (years.isNotEmpty) years.first == years.last ? '${years.first}' : '${years.first}–${years.last}',
                  if (seasons.length > 1) '${seasons.length} seasons',
                  '${c.main.length} episode${c.main.length == 1 ? '' : 's'}',
                  ...c.genres,
                ].join(' · '),
                watched == 0 ? 'Not started' : (allWatched ? 'All watched' : '$watched of ${c.main.length} watched'),
                ...tvInfoLines(model.collectionInfo(c)),
                ...tvLanguageLines(c.main),
              ]
            : [
          [if (c.year != null) '${c.year}', ?c.genre].join(' · '),
          [
            '${c.main.length} video${c.main.length == 1 ? '' : 's'}',
            if (extras > 0) '$extras extra${extras == 1 ? '' : 's'}',
            if (c.totalDuration > Duration.zero) collectionLength(c.totalDuration),
            if (c.main.length > 1) '$watched watched',
          ].join(' · '),
        ],
        buttons: [
          ?play,
          // Shuffle (0.2.6): the seasons in its shuffle (More options has one season, and which).
          if (c.videos.length > 1)
            TvButton(
              key: const ValueKey('tv-page-shuffle'),
              label: 'Shuffle',
              icon: Icons.shuffle,
              onPressed: () => tvPlayShuffled(context, c),
            ),
          if (show)
            TvIconButton(
              key: const ValueKey('tv-show-watched'),
              icon: allWatched ? Icons.check_circle : Icons.check_circle_outline,
              label: allWatched ? 'Mark all as not watched' : 'Mark all as watched',
              on: allWatched,
              onPressed: () => model.setWatched([for (final v in c.main) v.id], !allWatched),
            ),
          TvIconButton(
            icon: fav ? Icons.favorite : Icons.favorite_border,
            label: fav ? 'Remove from favourites' : 'Add to favourites',
            on: fav,
            onPressed: () => model.setFavourite(c, !fav),
          ),
          TvIconButton(
            icon: Icons.more_horiz,
            label: 'More options',
            // With seasons, the one showing can be downloaded or kept offline on its own (0.2.3).
            onPressed: () => showCollectionOptions(context, c,
                onPage: true,
                season: groups.length > 1 && groups[group].$1 != null
                    ? (heading: groups[group].$1!, label: labels[group], videos: videos)
                    : null),
          ),
        ],
        below: switch (c.description ?? (show ? c.main.map((v) => v.showPlot).whereType<String>().firstOrNull : null)) {
          null => null,
          final d => TvDescription(d, lines: 2, title: c.name),
        },
        after: groups.length > 1
            ? Focus(
                focusNode: _seasons,
                child: TvNavZone(
                  id: 'seasons',
                  child: TvTabBar(labels: labels, selected: group, onSelect: (i) => setState(() => _group = i)),
                ),
              )
            : null,
      ),
      items: videos,
      itemBuilder: (context, v, i, node) => _EpisodeRow(video: v, node: node, isNext: v.id == next?.id),
    );
    if (groups.length < 2) return page;
    // Back (0.2.8): from an episode, up to the seasons first; from there, back a page.
    return TvBackSteps(rungs: [
      TvBackRung(node: _seasons),
      TvBackRung(holds: (f) => f.context?.findAncestorWidgetOfExactType<_EpisodeRow>() != null),
    ], child: page);
  }
}

/// A film's page on the TV (10 Dec 2026, media redesign Part 2): its poster, name, year, length,
/// genres, subtitles and film collections; Play / Continue from 1:12:05 (focused first), Start over,
/// watched, the heart and More options; its description; then its parts and extras as rows.
class _TvFilmPage extends StatelessWidget {
  const _TvFilmPage({required this.film});
  final VideoCollection film;

  @override
  Widget build(BuildContext context) {
    final model = context.watch<VideoLibraryModel>();
    final nav = context.read<AppNav>();
    final c = film;
    final v = filmVideo(model, c);
    final ids = [for (final x in c.main) x.id];
    final place = model.placeOf(v.id);
    final started = place?.inProgress ?? false;
    final watched = ids.isNotEmpty && ids.every((id) => model.placeOf(id)?.watched ?? false);
    final fav = model.isFavourite(c);
    final part = c.main.length > 1 ? ' part ${c.main.indexOf(v) + 1}' : '';
    final length = c.main.fold(Duration.zero, (a, x) => a + x.duration);
    // A film's poster is tall, unless the user gave this film its own shape.
    final shape = model.ownCollectionShapeOf(c) ?? PictureShape.tall;
    final groups = isFilm(c) ? model.groups.of(c.key) : const [];
    final description = c.description ?? c.main.map((x) => x.description).whereType<String>().firstOrNull;
    final rows = [if (c.main.length > 1) ...c.main, for (final x in c.videos) if (x.extra) x];
    return TvDetailPage<VideoItem>(
      nav: 'film',
      itemHeight: 66,
      header: TvDetailHeader(
        picture: DownloadProgressOverlay(
            ids: [for (final x in c.videos) x.id], child: tvFilePicture(model.coverFile(c), Icons.movie_outlined)),
        pictureWidth: shape == PictureShape.wide ? 240 : 130,
        aspectRatio: shape.aspect,
        kind: 'Film',
        title: c.name,
        lines: [
          [
            if (c.year != null) '${c.year}',
            if (length > Duration.zero) collectionLength(length),
            if (c.main.length > 1) '${c.main.length} parts',
            ...c.genres,
          ].join(' · '),
          if (started && v.duration > Duration.zero)
            '${(place!.progress(v.duration) * 100).round()}% watched · ${videoLengthOf(v.duration - place.position)} left'
          else if (watched)
            'Watched',
          ...tvInfoLines(model.collectionInfo(c)),
          ...tvLanguageLines(c.main),
          if (groups.isNotEmpty) 'In ${groups.map((g) => g.name).join(', ')}',
        ],
        buttons: [
          TvButton(
            key: const ValueKey('tv-film-play'),
            label: started ? 'Continue$part from ${videoLengthOf(resumeAt(place, v.duration))}' : 'Play$part',
            icon: Icons.play_arrow,
            primary: true,
            onPressed: () => nav.openVideo(v),
          ),
          if (started || watched)
            TvButton(
              key: const ValueKey('tv-film-start-over'),
              label: 'Start over',
              icon: Icons.replay,
              onPressed: () async {
                await model.setWatched(ids, false);
                if (c.main.isNotEmpty) nav.openVideo(c.main.first);
              },
            ),
          TvIconButton(
            key: const ValueKey('tv-film-watched'),
            icon: watched ? Icons.check_circle : Icons.check_circle_outline,
            label: watched ? 'Mark as not watched' : 'Mark as watched',
            on: watched,
            onPressed: () => model.setWatched(ids, !watched),
          ),
          TvIconButton(
            icon: fav ? Icons.favorite : Icons.favorite_border,
            label: fav ? 'Remove from favourites' : 'Add to favourites',
            on: fav,
            onPressed: () => model.setFavourite(c, !fav),
          ),
          TvIconButton(
            icon: Icons.more_horiz,
            label: 'More options',
            onPressed: () => showCollectionOptions(context, c, onPage: true),
          ),
        ],
        below: description == null ? null : TvDescription(description, lines: 3, title: c.name),
      ),
      items: rows,
      itemBuilder: (context, x, i, node) => _EpisodeRow(video: x, node: node, isNext: false),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({required this.video, required this.node, required this.isNext});
  final VideoItem video;
  final FocusNode node;
  final bool isNext;

  @override
  Widget build(BuildContext context) {
    final model = context.read<VideoLibraryModel>();
    final nav = context.read<AppNav>();
    final place = context.select<VideoLibraryModel, VideoPlace?>((m) => m.placeOf(video.id));
    final watched = place?.watched ?? false;
    final started = place?.inProgress ?? false;
    final label = video.episodeLabel;
    final length = video.duration > Duration.zero ? videoLengthOf(video.duration) : null;
    return TvRow(
      key: ValueKey('tv-episode:${video.id}'),
      focusNode: node,
      height: 66,
      highlight: isNext,
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: 96,
          height: 54,
          child: Stack(fit: StackFit.expand, children: [
            tvFilePicture(model.thumbFile(video), Icons.movie_outlined),
            // Downloading: how far it's got, along the top (27 Oct).
            Positioned(left: 0, right: 0, top: 0, child: DownloadProgressBar(ids: [video.id], height: 3)),
            if (started)
              Align(
                alignment: Alignment.bottomCenter,
                child: LinearProgressIndicator(
                  value: place!.progress(video.duration).clamp(0.0, 1.0),
                  minHeight: 3,
                  color: AppColors.accent,
                  backgroundColor: Colors.black54,
                ),
              ),
          ]),
        ),
      ),
      title: label == null ? video.title : '$label · ${video.title}',
      subtitle: [
        ?length,
        ?scoreText(video.info),
        if (watched) 'Watched' else if (started) '${(place!.progress(video.duration) * 100).round()}% watched',
      ].join(' · '),
      trailing: watched ? Icon(Icons.check_circle, size: 20, color: AppColors.textDim) : null,
      focusedHint: 'Hold OK for options',
      onPressed: () => nav.openVideo(video),
      onHold: () => showVideoOptions(context, video, onPage: true),
    );
  }
}

/// "42:10" or "1:02:10".
String videoLengthOf(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

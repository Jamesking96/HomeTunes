// The TV's Videos screen (0.2.0, step 2 of the TV interface): tabs for Collections, All videos,
// Continue watching and Favourites, as grids of posters and pictures with the A–Z strip. A
// collection opens its page; a video starts playing.
//
// 0.2.5 (the user, 29 Oct: "a new category at the top of the TV's Video tab that splits the shows
// up based on the type they are", and "more sort & filter options … to see things like Anime, TV
// or Films without looking through the whole list"):
//  * a row of type buttons under the tabs: All · Anime · TV · Films (and any other type the
//    libraries name; state/video_types.dart). Resting on one shows it, as the tabs do, and it
//    applies in whichever tab is showing;
//  * Filter, at the end of that row: watched state, genre, and on this device / streamed /
//    downloaded, with Clear filters;
//  * Sort adds Most episodes (collections) and Not watched first, and Reverse the order.
// What's picked stays while HomeTunes is open (the page is kept when another place is chosen).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/video_group.dart';
import '../../models/video_item.dart';
import '../../state/library_index.dart' show sortKey;
import '../../state/library_model.dart';
import '../../state/video_groups.dart' show collectionScore, isFilm, videoScore;
import '../../state/video_library_model.dart';
import '../../state/video_types.dart';
import '../nav.dart';
import 'tv_browse.dart';
import 'tv_groups.dart' show tvGroupTile, showTvGroupSuggestions;
import 'tv_items.dart';
import 'tv_music.dart' show tvEmptyLibraryHints, tvLibraryHints;
import 'tv_nav.dart';
import 'tv_options.dart';
import '../widgets/card_size_button.dart' show cardSizeOf;
import '../../state/settings/settings_groups.dart' as prefs;

/// Film collections (step 4, 9 Nov 2026), as on the PC: Collections holds the user's groups of
/// films and the shows and films not in one; All videos is every show and film; Every video is
/// each video on its own.
enum TvVideoTab {
  collections('Collections'),
  all('All videos'),
  every('Every video'),
  continueWatching('Continue watching'),
  favourites('Favourites');

  const TvVideoTab(this.label);
  final String label;
}

enum TvVideoSort {
  title('A–Z'),
  genre('Genre'),
  recentlyAdded('Recently added'),
  recentlyWatched('Recently watched'),
  mostEpisodes('Most episodes'),
  notWatchedFirst('Not watched first'),
  rating('Rating');

  const TvVideoSort(this.label);
  final String label;

  /// Whether this sort applies to videos one by one (Most episodes is for collections).
  bool get forVideos => this != mostEpisodes;
}

class TvVideosScreen extends StatefulWidget {
  const TvVideosScreen({super.key});

  @override
  State<TvVideosScreen> createState() => _TvVideosScreenState();
}

class _TvVideosScreenState extends State<TvVideosScreen> {
  var _tab = TvVideoTab.collections;
  var _sort = TvVideoSort.title;
  var _reverse = false;
  var _choice = const VideoChoice();

  /// The row of types and Filter (0.2.8: Back from the videos comes here first).
  final _typesRow = FocusNode(debugLabel: 'tv video types row', skipTraversal: true, canRequestFocus: false);

  @override
  void dispose() {
    _typesRow.dispose();
    super.dispose();
  }

  WatchState _stateOf(VideoLibraryModel v, VideoCollection c) => collectionWatchState(
        watchedCount: v.watchedCount(c),
        main: c.main.length,
        started: c.main.any((x) => v.placeOf(x.id)?.inProgress ?? false),
      );

  List<T> _reversed<T>(List<T> list) => _reverse ? list.reversed.toList() : list;

  List<VideoCollection> _sortedCollections(VideoLibraryModel v, List<VideoCollection> list) => _reversed(switch (_sort) {
        TvVideoSort.title => list, // the model keeps them A–Z
        TvVideoSort.genre => byGenre<VideoCollection>(list, (c) => c.genres, (c) => c.name),
        TvVideoSort.recentlyAdded => [...list]..sort((a, b) => b.addedMs.compareTo(a.addedMs)),
        TvVideoSort.recentlyWatched => [...list]..sort((a, b) => v.lastWatchedMs(b).compareTo(v.lastWatchedMs(a))),
        TvVideoSort.mostEpisodes => byMostEpisodes(list),
        TvVideoSort.rating => [...list]..sort((a, b) => (collectionScore(b) ?? -1).compareTo(collectionScore(a) ?? -1)),
        TvVideoSort.notWatchedFirst => byNotWatchedFirst<VideoCollection>(list, (c) => _stateOf(v, c), (c) => c.name),
      });

  List<VideoItem> _sortedVideos(VideoLibraryModel v, List<VideoItem> list) => _reversed(switch (_sort) {
        TvVideoSort.rating => [...list]..sort((a, b) => (videoScore(b) ?? -1).compareTo(videoScore(a) ?? -1)),
        TvVideoSort.title || TvVideoSort.mostEpisodes => [...list]..sort((a, b) => sortKey(a.title).compareTo(sortKey(b.title))),
        TvVideoSort.genre => byGenre<VideoItem>(list, (x) => x.genres, (x) => '${x.collection} ${x.title}'),
        TvVideoSort.recentlyAdded => [...list]..sort((a, b) => (b.addedMs ?? 0).compareTo(a.addedMs ?? 0)),
        TvVideoSort.recentlyWatched => [...list]
          ..sort((a, b) => (v.placeOf(b.id)?.updatedMs ?? 0).compareTo(v.placeOf(a.id)?.updatedMs ?? 0)),
        TvVideoSort.notWatchedFirst => byNotWatchedFirst<VideoItem>(list, (x) => videoWatchState(v.placeOf(x.id)), (x) => x.title),
      });

  /// The A–Z strip only makes sense in A–Z order.
  bool get _azStrip => _sort == TvVideoSort.title && !_reverse;

  /// The sort as the button says it.
  String get _sortLabel => _sort == TvVideoSort.title && _reverse ? 'Z–A' : '${_sort.label}${_reverse ? ', reversed' : ''}';

  Future<void> _chooseSort(BuildContext context) => showTvOptions(context, title: 'Sort videos', options: [
        for (final s in TvVideoSort.values)
          if (_tab != TvVideoTab.every || s.forVideos)
            TvOption(s.label, s == _sort ? Icons.check : Icons.sort, () => setState(() => _sort = s)),
        TvOption(_reverse ? 'Reverse the order: on' : 'Reverse the order: off', _reverse ? Icons.check : Icons.swap_vert,
            subtitle: 'The same sort, the other way round', () => setState(() => _reverse = !_reverse)),
      ]);

  /// The Filter panel: each choice opens its own list; Clear filters once any is set.
  Future<void> _chooseFilters(BuildContext context, List<String> genres, List<String> sounds) {
    String any<T>(T? x, String Function(T) label) => x == null ? 'Any' : label(x);
    return showTvOptions(context, title: 'Filter videos', subtitle: _choice.type == null ? null : 'Within ${_choice.type}', options: [
      TvOption('Watched: ${any(_choice.watch, (w) => w.label)}', Icons.done_all, opensMore: true, () {
        showTvOptions(context, title: 'Watched', options: [
          TvOption('Any', _choice.watch == null ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(clear: {'watch'}))),
          for (final w in WatchState.values)
            TvOption(w.label, _choice.watch == w ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(watch: w))),
        ]);
      }),
      TvOption('Genre: ${any(_choice.genre, (g) => g)}', Icons.theater_comedy_outlined, opensMore: true, () {
        showTvOptions(context, title: 'Genre', options: [
          TvOption('Any', _choice.genre == null ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(clear: {'genre'}))),
          for (final g in genres)
            TvOption(g, _choice.genre == g ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(genre: g))),
        ]);
      }),
      TvOption('Source: ${any(_choice.source, (s) => s.label)}', Icons.cloud_outlined, opensMore: true, () {
        showTvOptions(context, title: 'Source', options: [
          TvOption('Any', _choice.source == null ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(clear: {'source'}))),
          for (final s in SourceChoice.values)
            TvOption(s.label, _choice.source == s ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(source: s))),
        ]);
      }),
      // 19 Dec 2026, Part 9: "Filter videos by sound language". Only once there's a choice to make.
      if (sounds.length > 1 || _choice.sound != null)
        TvOption('Sound language: ${any(_choice.sound, (s) => s)}', Icons.record_voice_over_outlined, opensMore: true, () {
          showTvOptions(context, title: 'Sound language', options: [
            TvOption('Any', _choice.sound == null ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(clear: {'sound'}))),
            for (final s in sounds)
              TvOption(s, _choice.sound == s ? Icons.check : Icons.remove, () => setState(() => _choice = _choice.copyWith(sound: s))),
          ]);
        }),
      if (_choice.filters > 0)
        TvOption('Clear filters', Icons.filter_alt_off_outlined, () => setState(() => _choice = _choice.withoutFilters)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final videos = context.watch<VideoLibraryModel>();
    final lib = context.read<LibraryModel>();
    final nav = context.read<AppNav>();
    if (nav.takeView(AppNav.favouriteVideosView)) _tab = TvVideoTab.favourites;
    if (_tab == TvVideoTab.every && !_sort.forVideos) _sort = TvVideoSort.title;
    final collectionAspect = lib.settings.video.collectionPictureShape.aspect;
    final videoAspect = lib.settings.video.videoPictureShape.aspect;

    // The types there are (a type that's gone, after a resync or an edit, falls back to All).
    final types = orderTypes([for (final c in videos.collections) collectionType(c)]);
    if (_choice.type != null && !types.contains(_choice.type)) _choice = _choice.copyWith(clear: {'type'});
    final key = '${_choice.type}-${_choice.watch?.name}-${_choice.genre}-${_choice.source?.name}-${_choice.sound}-${_sort.name}-$_reverse';

    List<VideoCollection> chosen(List<VideoCollection> list) => chooseCollections(list, _choice, stateOf: (c) => _stateOf(videos, c));
    List<VideoItem> chosenVideos(List<VideoItem> list) => chooseVideos(list, _choice, placeOf: videos.placeOf);
    // The genres the Filter offers: those among what the type shows.
    final genres = _tab == TvVideoTab.every || _tab == TvVideoTab.continueWatching
        ? genresOf(videos: chooseVideos(videos.videos, VideoChoice(type: _choice.type), placeOf: videos.placeOf))
        : genresOf(collections: chooseCollections(videos.collections, VideoChoice(type: _choice.type), stateOf: (c) => _stateOf(videos, c)));
    // The sound languages the Filter offers (Part 9), the same way.
    final sounds = _tab == TvVideoTab.every || _tab == TvVideoTab.continueWatching
        ? soundLanguagesOf(videos: chooseVideos(videos.videos, VideoChoice(type: _choice.type), placeOf: videos.placeOf))
        : soundLanguagesOf(collections: chooseCollections(videos.collections, VideoChoice(type: _choice.type), stateOf: (c) => _stateOf(videos, c)));

    Widget nothing() => TvEmpty(
          icon: Icons.filter_alt_off_outlined,
          title: 'Nothing matches',
          message: _choice.filters > 0 ? 'No ${_choice.type ?? 'videos'} match the filters chosen.' : 'There\'s nothing of this type here.',
          action: _choice.filters > 0
              ? TvButton(
                  label: 'Clear filters',
                  icon: Icons.filter_alt_off_outlined,
                  onPressed: () => setState(() => _choice = _choice.withoutFilters),
                )
              : null,
        );

    Widget collections(List<VideoCollection> list, String name) {
      final shown = chosen(list);
      if (shown.isEmpty) return nothing();
      return TvAzGrid<VideoCollection>(
        key: ValueKey('$name-$key'),
        items: _sortedCollections(videos, shown),
        tileWidth: prefs.tvTileWidth(collectionAspect < 1 ? 132 : 180, cardSizeOf(context, prefs.CardPage.videos)),
        aspectRatio: collectionAspect,
        letterOf: _azStrip ? (c) => tvLetterOf(c.name) : null,
        itemBuilder: (context, c, i, node, w) => tvCollectionTile(context, c, node: node, width: w, aspectRatio: collectionAspect),
      );
    }

    // The Collections tab (step 4): the user's groups of films first, then every show and film,
    // those in a group too (23 Dec 2026). A group shows when any of its films passes the type and
    // filters.
    Widget withGroups() {
      final groups = [
        for (final g in videos.groups.all)
          if (chosen(videos.filmsIn(g)).isNotEmpty || (g.keys.isEmpty && _choice.type == null && _choice.filters == 0)) g,
      ];
      final rest = _sortedCollections(videos, chosen(videos.collections));
      if (groups.isEmpty && rest.isEmpty) return nothing();
      final items = <Object>[...groups, ...rest];
      String name(Object x) => x is VideoGroup ? x.name : (x as VideoCollection).name;
      return TvAzGrid<Object>(
        key: ValueKey('collections-$key-${groups.length}'),
        items: items,
        tileWidth: prefs.tvTileWidth(collectionAspect < 1 ? 132 : 180, cardSizeOf(context, prefs.CardPage.videos)),
        aspectRatio: collectionAspect,
        letterOf: _azStrip && groups.isEmpty ? (x) => tvLetterOf(name(x)) : null,
        itemBuilder: (context, x, i, node, w) => x is VideoGroup
            ? tvGroupTile(context, x, node: node, width: w, aspectRatio: collectionAspect)
            : tvCollectionTile(context, x as VideoCollection, node: node, width: w, aspectRatio: collectionAspect),
      );
    }

    final Widget body;
    if (videos.videos.isEmpty) {
      body = TvEmpty(
        icon: Icons.video_library_outlined,
        title: videos.busy ? 'Looking through your folders…' : 'No videos yet',
        message: videos.busy ? null : 'Choose the folders your videos are in, on a USB drive or the TV itself, or connect a server.',
        action: videos.busy
            ? null
            : TvButton(
                label: 'Add video folders',
                icon: Icons.folder_open,
                primary: true,
                onPressed: () => nav.openSettings('library', setting: 'library-video-folders')),
      );
    } else {
      final grid = switch (_tab) {
        TvVideoTab.collections => withGroups(),
        TvVideoTab.all => collections(videos.collections, 'all'),
        TvVideoTab.favourites => videos.favouriteCollections.isEmpty
            ? const TvEmpty(
                icon: Icons.favorite_border,
                title: 'No favourites yet',
                message: 'Hold OK on a collection and choose Add to favourites.')
            : collections(videos.favouriteCollections, 'favourites'),
        TvVideoTab.every => () {
            final shown = chosenVideos(videos.videos);
            if (shown.isEmpty) return nothing();
            return TvAzGrid<VideoItem>(
              key: ValueKey('videos-$key'),
              items: _sortedVideos(videos, shown),
              tileWidth: prefs.tvTileWidth(videoAspect < 1 ? 132 : 180, cardSizeOf(context, prefs.CardPage.videos)),
              aspectRatio: videoAspect,
              letterOf: _azStrip ? (v) => tvLetterOf(v.title) : null,
              itemBuilder: (context, v, i, node, w) => tvVideoTile(context, v, node: node, width: w, aspectRatio: videoAspect),
            );
          }(),
        TvVideoTab.continueWatching => videos.continueWatching.isEmpty
            ? const TvEmpty(icon: Icons.play_circle_outline, title: 'Nothing part-watched', message: 'Videos you stop part-way through show here.')
            : () {
                final shown = chosenVideos(videos.continueWatching);
                if (shown.isEmpty) return nothing();
                return TvAzGrid<VideoItem>(
                  key: ValueKey('continue-$key'),
                  items: shown,
                  tileWidth: prefs.tvTileWidth(180, cardSizeOf(context, prefs.CardPage.videos)),
                  itemBuilder: (context, v, i, node, w) => tvVideoTile(context, v, node: node, width: w),
                );
              }(),
      };
      // The type buttons and Filter, over the grid.
      final labels = ['All', ...types];
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Focus(
          focusNode: _typesRow,
          child: SizedBox(
          height: 40,
          child: Row(children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: TvNavZone(id: 'types', labels: true, child: TvTabBar(
                  key: const ValueKey('tv-video-types'),
                  labels: labels,
                  selected: _choice.type == null ? 0 : labels.indexOf(_choice.type!),
                  onSelect: (i) => setState(() => _choice = i == 0 ? _choice.copyWith(clear: {'type'}) : _choice.copyWith(type: labels[i])),
                )),
              ),
            ),
            TvNavZone(id: 'filters', child: Row(mainAxisSize: MainAxisSize.min, children: [
            // Suggested collections (step 5): made only on a yes.
            if (_tab == TvVideoTab.collections && videos.ungrouped.where(isFilm).length >= 2) ...[
              TvButton(
                key: const ValueKey('tv-suggest'),
                label: 'Suggested',
                icon: Icons.auto_awesome_outlined,
                onPressed: () => showTvGroupSuggestions(context),
              ),
              const SizedBox(width: 10),
            ],
            TvButton(
              key: const ValueKey('tv-video-filter'),
              label: _choice.filters == 0 ? 'Filter' : 'Filter (${_choice.filters})',
              icon: Icons.filter_list,
              primary: _choice.filters > 0,
              onPressed: () => _chooseFilters(context, genres, sounds),
            ),
            ])),
            const SizedBox(width: 10),
          ]),
        )),
        const SizedBox(height: 8),
        Expanded(child: grid),
      ]);
    }

    return TvPageHints(
      tab: AppNav.videosTab,
      hints: videos.videos.isEmpty && !videos.busy ? tvEmptyLibraryHints : tvLibraryHints,
      child: TvPage(
        nav: 'videos',
        title: 'Videos',
        tabs: TvTabBar(
          labels: [for (final t in TvVideoTab.values) t.label],
          selected: _tab.index,
          onSelect: (i) => setState(() => _tab = TvVideoTab.values[i]),
        ),
        // Back: the videos → the types → the tabs → the menu (0.2.8).
        rows: [if (videos.videos.isNotEmpty) _typesRow],
        actions: [
          if (_tab != TvVideoTab.continueWatching && videos.videos.isNotEmpty)
            TvButton(
              key: const ValueKey('tv-sort'),
              label: 'Sort: $_sortLabel',
              icon: Icons.sort,
              onPressed: () => _chooseSort(context),
            ),
        ],
        body: body,
      ),
    );
  }
}

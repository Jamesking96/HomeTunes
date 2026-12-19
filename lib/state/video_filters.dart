// Videos (0.1.40): the Videos tab's search, "show" chips, filters and sort orders, as plain functions
// (no Flutter), so they're unit tested directly (test/videos_test.dart).
import '../models/video_item.dart';
import 'video_groups.dart' show collectionScore, criticsFilterChoices, criticsFilterValues, infoOfCollection, ratingFilterChoices, ratingFilterValues, videoScore;
import 'library_index.dart' show sortKey;
import 'filters.dart';
import 'sort_order.dart';
import 'source_filter.dart';
import 'video_languages_summary.dart' show soundLanguageNames;

/// The chips along the top of the Videos tab.
enum VideoShow { all, continueWatching, unwatched, watched }

/// The sort menu. Some sorts split the grid into headed groups.
enum VideoSort { collection, season, title, genre, recentlyAdded, recentlyWatched, year, longest, rating }

String videoShowLabel(VideoShow s) => switch (s) {
      VideoShow.all => 'All',
      VideoShow.continueWatching => 'Continue watching',
      VideoShow.unwatched => 'Not watched',
      VideoShow.watched => 'Watched',
    };

String videoSortLabel(VideoSort s) => switch (s) {
      VideoSort.collection => 'Collection',
      VideoSort.season => 'Season',
      VideoSort.title => 'Title',
      VideoSort.genre => 'Genre',
      VideoSort.recentlyAdded => 'Recently added',
      VideoSort.recentlyWatched => 'Recently watched',
      VideoSort.year => 'Year',
      VideoSort.longest => 'Length',
      VideoSort.rating => 'Rating',
    };

/// What each video sort orders by, for Ascending / Descending (0.1.69).
SortWords videoSortWords(VideoSort s) => switch (s) {
      VideoSort.collection || VideoSort.title || VideoSort.genre => SortWords.text,
      VideoSort.season => SortWords.order,
      VideoSort.recentlyAdded || VideoSort.recentlyWatched || VideoSort.year => SortWords.date,
      VideoSort.longest => SortWords.length,
      VideoSort.rating => SortWords.number,
    };

/// Whether a video with [place] belongs under chip [show].
bool videoShown(VideoShow show, VideoPlace? place) => switch (show) {
      VideoShow.all => true,
      VideoShow.continueWatching => place != null && place.inProgress,
      VideoShow.unwatched => place == null || !place.watched,
      VideoShow.watched => place != null && place.watched,
    };

/// Videos whose title, collection, genre or year contain every word of [query] (any order).
List<VideoItem> searchVideos(List<VideoItem> videos, String query) {
  final words = filterWords(query);
  if (words.isEmpty) return videos;
  return [
    for (final v in videos)
      if (searchText('${v.title} ${v.collection} ${v.genre ?? ''} ${v.year ?? ''}') case final t when words.every(t.contains)) v
  ];
}

int _byTitle(VideoItem a, VideoItem b) {
  final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  return t != 0 ? t : a.path.compareTo(b.path);
}

/// The heading for things with no genre in the Genre sorts (always last).
const noGenreHeading = 'Genre not known';

/// Groups [items] under each of their genres, A–Z, then [noGenreHeading] for those with none.
/// Something with two genres is listed under both (as in a music app's genre lists).
List<(String, List<T>)> groupByGenre<T>(List<T> items, List<String> Function(T x) genresOf) {
  final groups = <String, List<T>>{};
  final spelling = <String, String>{};
  final none = <T>[];
  for (final x in items) {
    final gs = genresOf(x);
    if (gs.isEmpty) none.add(x);
    for (final g in gs) {
      final k = g.toLowerCase();
      spelling.putIfAbsent(k, () => g);
      (groups[k] ??= []).add(x);
    }
  }
  final keys = groups.keys.toList()..sort((a, b) => sortKey(a).compareTo(sortKey(b)));
  return [
    for (final k in keys) (spelling[k]!, groups[k]!),
    if (none.isNotEmpty) (noGenreHeading, none),
  ];
}

/// Sorts [videos] and, for the collection, season, genre and year sorts, splits them into groups with a heading.
/// Other sorts give one group with no heading. Collections are A–Z and within one the videos go
/// by title, which puts numbered episodes ("01 …", "02 …") in order.
List<(String?, List<VideoItem>)> sortVideos(
  List<VideoItem> videos,
  VideoSort sort, {
  Map<String, VideoPlace> places = const {},
  GroupLabel? groupLabel,
}) {
  final list = List.of(videos);
  switch (sort) {
    case VideoSort.collection:
      final groups = <String, List<VideoItem>>{};
      for (final v in list..sort(_byTitle)) {
        (groups[v.collection] ??= []).add(v);
      }
      final keys = groups.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return [for (final k in keys) (k, groups[k]!)];
    case VideoSort.season:
      // Each collection's seasons in watching order, a heading each ("Silo · Season 1");
      // a collection that isn't split into seasons gets just its name.
      final byCollection = <String, List<VideoItem>>{};
      for (final v in list) {
        (byCollection[v.collection] ??= []).add(v);
      }
      final names = byCollection.keys.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return [for (final name in names) ..._seasonGroups(name, byCollection[name]!, groupLabel)];
    case VideoSort.year:
      final groups = <int?, List<VideoItem>>{};
      for (final v in list..sort(_byTitle)) {
        (groups[v.year] ??= []).add(v);
      }
      final years = groups.keys.whereType<int>().toList()..sort((a, b) => b.compareTo(a));
      return [
        for (final y in years) ('$y', groups[y]!),
        if (groups[null] != null) ('Year not known', groups[null]!),
      ];
    case VideoSort.title:
      return [(null, list..sort(_byTitle))];
    case VideoSort.genre:
      // Under each genre: by collection (A–Z), each in watching order.
      final byCollection = <String, List<VideoItem>>{};
      for (final v in list) {
        (byCollection[v.collection] ??= []).add(v);
      }
      final names = byCollection.keys.toList()..sort((a, b) => sortKey(a).compareTo(sortKey(b)));
      final ordered = [for (final n in names) ...sortForCollection(byCollection[n]!)];
      return [...groupByGenre<VideoItem>(ordered, (v) => v.genres)];
    case VideoSort.recentlyAdded:
      return [
        (null, list..sort((a, b) {
          final c = (b.addedMs ?? 0).compareTo(a.addedMs ?? 0);
          return c != 0 ? c : _byTitle(a, b);
        }))
      ];
    case VideoSort.recentlyWatched:
      // Watched or started ones first, most recent first; the rest by title.
      return [
        (null, list..sort((a, b) {
          final c = (places[b.id]?.updatedMs ?? 0).compareTo(places[a.id]?.updatedMs ?? 0);
          return c != 0 ? c : _byTitle(a, b);
        }))
      ];
    case VideoSort.rating:
      // Highest rated first (Part 7); videos with no rating after, by title.
      return [
        (null, list..sort((a, b) {
          final c = (videoScore(b) ?? -1).compareTo(videoScore(a) ?? -1);
          return c != 0 ? c : _byTitle(a, b);
        }))
      ];
    case VideoSort.longest:
      return [
        (null, list..sort((a, b) {
          final c = b.duration.compareTo(a.duration);
          return c != 0 ? c : _byTitle(a, b);
        }))
      ];
  }
}

/// Names a season's group: the heading with the season's title ("Season 1 – Offline News").
typedef GroupLabel = String Function(String collection, String heading, List<VideoItem> list);

/// One collection's videos split by season / part / Specials / Extras, in watching order.
/// [label] gives each heading its season title; without it the one its folder gives is used.
List<(String, List<VideoItem>)> _seasonGroups(String name, List<VideoItem> videos, GroupLabel? label) {
  final seasons = <String, List<VideoItem>>{};
  for (final v in sortForCollection(videos)) {
    (seasons[VideoCollection.groupOf(v)] ??= []).add(v);
  }
  if (seasons.length == 1 && seasons.keys.single == 'Episodes') return [(name, seasons.values.single)];
  String named(String heading, List<VideoItem> list) {
    if (label != null) return label(name, heading, list);
    final title = list.first.season != null && list.first.season! > 0 ? list.first.seasonTitle : null;
    return title == null ? heading : '$heading – $title';
  }

  return [for (final e in seasons.entries) ('$name · ${named(e.key, e.value)}', e.value)];
}

/// Where to start playing: the saved place, unless it's right at the start or the video was
/// finished (then from the beginning).
Duration resumeAt(VideoPlace? place, Duration length) {
  if (place == null || place.position < const Duration(seconds: 5)) return Duration.zero;
  if (length > Duration.zero && isNearEnd(place.position, length)) return Duration.zero;
  return place.position;
}

/// Close enough to the end to count as watched: the last 5 %, or the last 20 seconds.
bool isNearEnd(Duration position, Duration length) {
  if (length <= Duration.zero) return false;
  return position >= length * 0.95 || length - position <= const Duration(seconds: 20);
}

// ---- the filter sheet ("Show only") ----
// The same sheet and rules as the Library and Audiobooks tabs (filters.dart: Filters, FilterField):
// pick one value per field, each list narrowed by the other picks, with counts.

/// Length groups, shortest first. Videos whose length isn't known yet aren't in any.
const videoLengthGroups = ['Under 10 minutes', '10–30 minutes', '30–60 minutes', '1–2 hours', 'Over 2 hours'];

String? videoLengthGroup(Duration d) {
  if (d <= Duration.zero) return null;
  final m = d.inSeconds / 60;
  if (m < 10) return videoLengthGroups[0];
  if (m < 30) return videoLengthGroups[1];
  if (m < 60) return videoLengthGroups[2];
  if (m <= 120) return videoLengthGroups[3];
  return videoLengthGroups[4];
}

/// Picture quality groups, best first. Unknown until the thumbnail has been made (or it's played).
const videoQualityGroups = ['4K', '1440p', '1080p', '720p', 'SD'];

String? videoQuality(VideoItem v) {
  final w = v.width, h = v.height;
  if (w == null || h == null || w <= 0 || h <= 0) return null;
  // Go by the shorter side, so portrait phone videos count by their width.
  final side = w < h ? w : h;
  final long = w < h ? h : w;
  if (side >= 2000 || long >= 3500) return '4K';
  if (side >= 1400 || long >= 2400) return '1440p';
  if (side >= 1000 || long >= 1800) return '1080p';
  if (side >= 700 || long >= 1200) return '720p';
  return 'SD';
}

int Function(String, String) _inOrder(List<String> order) => (a, b) => order.indexOf(a).compareTo(order.indexOf(b));

/// What the Videos tab can be filtered by.
final videoFilterFields = <FilterField<VideoItem>>[
  // On this device / streamed / downloaded (0.2.2), only when the videos come from more than one.
  sourceField<VideoItem>((v) => [sourceOfVideo(v)]),
  FilterField('Category', (v) => [if (v.category != null && v.category!.trim().isNotEmpty) v.category!.trim()]),
  FilterField('Collection', (v) => [if (v.collection.trim().isNotEmpty) v.collection.trim()]),
  FilterField('Genre', (v) => v.genres),
  FilterField('Decade', (v) => [?decadeOf(v.year)]),
  FilterField('Length', (v) => [?videoLengthGroup(v.duration)], order: _inOrder(videoLengthGroups)),
  FilterField('Picture', (v) => [?videoQuality(v)], order: _inOrder(videoQualityGroups)),
  FilterField('File type', (v) => [v.format]),
  // The languages it can be heard in (19 Dec 2026, Part 9: "Filter videos by sound language").
  FilterField('Sound language', soundLanguageNames, onlyWhenSeveral: true),
  // Ratings (Part 7): a minimum audience score, and a minimum critics' score.
  FilterField('Rating', (v) => ratingFilterValues(videoScore(v)), order: _inOrder(ratingFilterChoices)),
  FilterField('Critics', (v) => criticsFilterValues(v.info?.critics ?? v.showInfo?.critics),
      order: _inOrder(criticsFilterChoices), onlyWhenSeveral: true),
];

/// The videos that have every picked value.
List<VideoItem> filterVideos(List<VideoItem> videos, Filters filters) =>
    filters.isEmpty ? videos : [for (final v in videos) if (filters.matches(v, videoFilterFields)) v];

// ---- the Collections and Favourites sub-tabs ----

/// The Collections tab's sort menu.
enum CollectionSort { category, name, genre, recentlyAdded, recentlyWatched, mostVideos, year, rating }

String collectionSortLabel(CollectionSort s) => switch (s) {
      CollectionSort.category => 'Category',
      CollectionSort.name => 'Name',
      CollectionSort.genre => 'Genre',
      CollectionSort.recentlyAdded => 'Recently added',
      CollectionSort.recentlyWatched => 'Recently watched',
      CollectionSort.mostVideos => 'Most videos',
      CollectionSort.year => 'Year',
      CollectionSort.rating => 'Rating',
    };

/// What each collection sort orders by, for Ascending / Descending (0.1.69).
SortWords collectionSortWords(CollectionSort s) => switch (s) {
      CollectionSort.category || CollectionSort.name || CollectionSort.genre => SortWords.text,
      CollectionSort.recentlyAdded || CollectionSort.recentlyWatched || CollectionSort.year => SortWords.date,
      CollectionSort.mostVideos || CollectionSort.rating => SortWords.number,
    };

/// What the Collections tab can be filtered by.
final collectionFilterFields = <FilterField<VideoCollection>>[
  sourceField<VideoCollection>((c) => sourcesOfVideos(c.videos)),
  FilterField('Category', (c) => [if (c.category != null && c.category!.trim().isNotEmpty) c.category!.trim()]),
  FilterField('Genre', (c) => c.genres),
  FilterField('Decade', (c) => [?decadeOf(c.year)]),
  // A language any of its videos can be heard in (19 Dec 2026, Part 9).
  FilterField('Sound language', (c) => {for (final v in c.videos) ...soundLanguageNames(v)}, onlyWhenSeveral: true),
  FilterField('Rating', (c) => ratingFilterValues(collectionScore(c)), order: _inOrder(ratingFilterChoices)),
  FilterField('Critics', (c) => criticsFilterValues(infoOfCollection(c)?.critics),
      order: _inOrder(criticsFilterChoices), onlyWhenSeveral: true),
];

/// Collections whose name, category, genre or year contain every word of [query].
List<VideoCollection> searchCollections(List<VideoCollection> list, String query) {
  final words = filterWords(query);
  if (words.isEmpty) return list;
  return [
    for (final c in list)
      if (searchText('${c.name} ${c.category ?? ''} ${c.genre ?? ''} ${c.year ?? ''}') case final t when words.every(t.contains)) c
  ];
}

/// Sorts collections; the category sort splits them into headed groups (TV, Anime, Films…), and
/// the genre sort under each genre they have.
List<(String?, List<VideoCollection>)> sortCollections(
  List<VideoCollection> list,
  CollectionSort sort, {
  int Function(VideoCollection c)? lastWatched,
}) {
  int byName(VideoCollection a, VideoCollection b) => sortKey(a.name).compareTo(sortKey(b.name));
  final out = List.of(list);
  switch (sort) {
    case CollectionSort.category:
      final groups = <String, List<VideoCollection>>{};
      for (final c in out..sort(byName)) {
        (groups[c.category ?? 'Other'] ??= []).add(c);
      }
      final keys = groups.keys.toList()
        ..sort((a, b) => a == 'Other' ? 1 : b == 'Other' ? -1 : a.toLowerCase().compareTo(b.toLowerCase()));
      if (keys.length == 1) return [(null, groups[keys.single]!)];
      return [for (final k in keys) (k, groups[k]!)];
    case CollectionSort.name:
      return [(null, out..sort(byName))];
    case CollectionSort.genre:
      return [...groupByGenre<VideoCollection>(out..sort(byName), (c) => c.genres)];
    case CollectionSort.recentlyAdded:
      return [(null, out..sort((a, b) => b.addedMs != a.addedMs ? b.addedMs.compareTo(a.addedMs) : byName(a, b)))];
    case CollectionSort.recentlyWatched:
      final w = lastWatched ?? (_) => 0;
      return [(null, out..sort((a, b) => w(b) != w(a) ? w(b).compareTo(w(a)) : byName(a, b)))];
    case CollectionSort.mostVideos:
      return [(null, out..sort((a, b) => b.videos.length != a.videos.length ? b.videos.length.compareTo(a.videos.length) : byName(a, b)))];
    case CollectionSort.year:
      return [(null, out..sort((a, b) => (b.year ?? 0) != (a.year ?? 0) ? (b.year ?? 0).compareTo(a.year ?? 0) : byName(a, b)))];
    case CollectionSort.rating:
      // Highest rated first (Part 7); collections with no rating after, A–Z.
      final score = {for (final c in out) c: collectionScore(c) ?? -1};
      return [(null, out..sort((a, b) => score[b] != score[a] ? score[b]!.compareTo(score[a]!) : byName(a, b)))];
  }
}

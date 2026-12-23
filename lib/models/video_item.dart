// Videos (0.1.40): the Videos tab's data shapes.
//
// VideoItem is one video file found in the video folders (Settings › Folders & scanning), made
// by services/video_scanner.dart and saved in videos.json. Its collection, category, season,
// episode and title come from its folders and file name (services/video_names.dart) or its tags.
// VideoEdit is the user's changes to those details, kept apart from the file and laid over it,
// like TrackEdit for songs. VideoPlace is where the user got to in it, so it can carry on from
// there, and whether it's been watched. VideoCollection is a collection of videos, like an album
// (a series, a film, a folder of home videos), built from the videos by VideoLibraryModel.
import 'package:path/path.dart' as p;

import 'video_info.dart';
import 'video_languages.dart';

export 'video_info.dart';
export 'video_languages.dart';

/// The shape of a video's or a collection's picture on the Videos tab (Settings › Videos sets
/// the usual one; Edit details / Edit collection can give each its own; 0.1.40).
enum PictureShape {
  wide('Wide', 16 / 9),
  tall('Tall', 2 / 3),
  square('Square', 1);

  final String label;

  /// Width / height.
  final double aspect;
  const PictureShape(this.label, this.aspect);

  static PictureShape? byName(Object? name) => name is String ? values.asNameMap()[name] : null;
}

/// One video file.
class VideoItem {
  /// `video:<absolute path>`.
  final String id;
  final String path;
  final String title;

  /// The collection the video belongs to, like an album ("South Park", "Holiday 2024").
  final String collection;

  /// The category folder it's in ("TV", "Anime", "Films"), if any.
  final String? category;

  /// Season number (0 = specials) and episode number, when known.
  final int? season;
  final int? episode;

  /// A part of a season: season 1.2 is [season] 1, [subSeason] 2 (30 Sep; from folders like
  /// "Season 1.2", or Edit details). Null for a plain season.
  final int? subSeason;

  /// A named part of the collection that has no season number ("Alicization").
  final String? part;

  /// The season's own title, as its folder ("Season 1 - Offline News") or the series'
  /// tvshow.nfo names it. The user can give a season another one (VideoLibraryModel.seasonTitleOf).
  final String? seasonTitle;

  /// An extra (featurette, opening, deleted scene) rather than an episode.
  final bool extra;

  /// Set when the user marked this video's season as special (0.1.66), to the title they gave it
  /// ("OVA", "Movies"): it's listed under that heading after the normal seasons and Up next /
  /// playing on don't run into it. Not saved with the video; VideoLibraryModel puts it on when
  /// it builds the collections (from its own list of special seasons).
  final String? specialTitle;

  final int? year;

  /// One genre, or several in one line ("Comedy, Drama"; 4 Nov 2026: Jellyfin gives a list).
  /// [genres] splits it.
  final String? genre;
  final String? description;

  /// Its genres, split from [genre] ("Comedy, Drama" → Comedy and Drama).
  List<String> get genres => genresIn(genre);

  /// Zero until known (from the file's tags, or once a thumbnail has been made or it's played).
  final Duration duration;
  final int? width;
  final int? height;
  final int? modifiedMs;
  final int? sizeBytes;

  /// A small picture from the video (art/video/…jpg), made in the background after a scan.
  final String? thumb;

  /// A poster picture in the collection's folder (poster.jpg, folder.jpg…), if there is one.
  final String? cover;

  /// The season's own poster (10 Dec 2026, media redesign Part 6): `season01-poster.jpg` beside the
  /// show, `poster.jpg` / `folder.jpg` in its season folder, or a server's season picture.
  final String? seasonCover;

  /// The wide picture behind the top of its film's or show's page (23 Dec 2026): `backdrop.jpg` /
  /// `fanart.jpg` in the folder, or its server's.
  final String? backdrop;

  /// Its ratings and extra details (Part 7): from its .nfo or the server; null when none.
  final VideoInfo? info;

  /// Its series' ratings and extra details (tvshow.nfo, or the server's series).
  final VideoInfo? showInfo;

  /// Subtitle files beside the video (same name, or in a Subs folder); offered as choices.
  final List<String> subtitles;

  /// When HomeTunes first found the file (for "Recently added").
  final int? addedMs;

  /// Which version of the name-reading rules made this (the scanner re-reads older ones once).
  final int scan;

  /// The collection's description from a tvshow.nfo in its folder, if there is one.
  final String? showPlot;

  /// When the .nfo files it was read with were last changed (the scanner re-reads it when they
  /// change, even if the video didn't).
  final int? nfoMs;

  /// The video's format as the server reports it ("h264", "mpeg4", "msmpeg4v3"…; 0.2.8). Null
  /// when not known (local files: the player finds out when it opens).
  final String? videoCodec;

  /// The film series its .nfo names (`<set>`, 9 Nov 2026): offered as a suggested film
  /// collection. (Before, a `<set>` made the films one show's episodes.)
  final String? setName;

  /// The sound and subtitle languages inside it (19 Dec 2026, Part 9): from the server, or found by
  /// looking inside a file from a folder once in the background. Null until known.
  final VideoLanguages? languages;

  const VideoItem({
    required this.id,
    required this.path,
    required this.title,
    required this.collection,
    this.category,
    this.season,
    this.episode,
    this.subSeason,
    this.part,
    this.seasonTitle,
    this.extra = false,
    this.specialTitle,
    this.year,
    this.genre,
    this.description,
    this.duration = Duration.zero,
    this.width,
    this.height,
    this.modifiedMs,
    this.sizeBytes,
    this.thumb,
    this.cover,
    this.seasonCover,
    this.backdrop,
    this.info,
    this.showInfo,
    this.subtitles = const [],
    this.addedMs,
    this.scan = 0,
    this.showPlot,
    this.nfoMs,
    this.videoCodec,
    this.setName,
    this.languages,
  });

  static String idFor(String path) => 'video:$path';

  /// "MKV", "MP4"…
  String get format => p.extension(path).replaceFirst('.', '').toUpperCase();

  /// "1920×1080", or null when not known yet.
  String? get resolution => (width != null && height != null && width! > 0) ? '$width×$height' : null;

  /// "1", "1.2" (a season with a sub number), or null.
  String? get seasonLabel => season == null ? null : seasonText(season!, subSeason);

  /// "S1 E4", "S1.2 E3", "Special 3", "E12", or null.
  String? get episodeLabel {
    if (extra) return null;
    if (season == 0) return episode != null ? 'Special $episode' : 'Special';
    if (season != null && episode != null) return 'S$seasonLabel E$episode';
    if (episode != null) return 'E$episode';
    return null;
  }

  VideoItem _with({
    String? thumb,
    Duration? duration,
    int? width,
    int? height,
    String? title,
    String? collection,
    String? category,
    int? season,
    int? episode,
    int? subSeason,
    int? year,
    String? genre,
    String? description,
    bool? extra,
    String? specialTitle,
    Set<String> clear = const {},
  }) {
    final newSeason = clear.contains('season') ? null : (season ?? this.season);
    // Emptying the season empties its sub number too; a new season number without one keeps the
    // old sub number only if the edit doesn't say otherwise.
    final newSub = newSeason == null || clear.contains('subSeason') ? null : (subSeason ?? this.subSeason);
    return VideoItem(
        id: id,
        path: path,
        title: title ?? this.title,
        collection: collection ?? this.collection,
        category: clear.contains('category') ? null : (category ?? this.category),
        season: newSeason,
        episode: clear.contains('episode') ? null : (episode ?? this.episode),
        subSeason: newSub,
        part: part,
        // A season number changed by an edit: the old season's title no longer applies.
        seasonTitle: newSeason != this.season || newSub != this.subSeason ? null : seasonTitle,
        extra: extra ?? this.extra,
        specialTitle: clear.contains('specialTitle') ? null : (specialTitle ?? this.specialTitle),
        year: clear.contains('year') ? null : (year ?? this.year),
        genre: clear.contains('genre') ? null : (genre ?? this.genre),
        description: clear.contains('description') ? null : (description ?? this.description),
        duration: duration ?? this.duration,
        width: width ?? this.width,
        height: height ?? this.height,
        modifiedMs: modifiedMs,
        sizeBytes: sizeBytes,
        thumb: thumb ?? this.thumb,
        cover: cover,
        seasonCover: seasonCover,
        backdrop: backdrop,
        info: info,
        showInfo: showInfo,
        subtitles: subtitles,
        addedMs: addedMs,
        scan: scan,
        showPlot: showPlot,
        nfoMs: nfoMs,
        videoCodec: videoCodec,
        setName: setName,
        languages: languages,
      );
  }

  /// A copy with things learned after the scan: its thumbnail, length and picture size.
  VideoItem copyWith({String? thumb, Duration? duration, int? width, int? height}) =>
      _with(thumb: thumb, duration: duration, width: width, height: height);

  /// A copy with other pictures: a server video's still and poster, once downloaded (0.2.1).
  VideoItem withPictures({String? thumb, String? cover, String? seasonCover, String? backdrop}) => VideoItem(
        id: id,
        path: path,
        title: title,
        collection: collection,
        category: category,
        season: season,
        episode: episode,
        subSeason: subSeason,
        part: part,
        seasonTitle: seasonTitle,
        extra: extra,
        specialTitle: specialTitle,
        year: year,
        genre: genre,
        description: description,
        duration: duration,
        width: width,
        height: height,
        modifiedMs: modifiedMs,
        sizeBytes: sizeBytes,
        thumb: thumb ?? this.thumb,
        cover: cover ?? this.cover,
        seasonCover: seasonCover ?? this.seasonCover,
        backdrop: backdrop ?? this.backdrop,
        info: info,
        showInfo: showInfo,
        subtitles: subtitles,
        addedMs: addedMs,
        scan: scan,
        showPlot: showPlot,
        nfoMs: nfoMs,
        videoCodec: videoCodec,
        setName: setName,
        languages: languages,
      );

  /// A copy with the languages found inside it (19 Dec 2026, Part 9).
  VideoItem withLanguages(VideoLanguages languages) => _copy(info: info, showInfo: showInfo, languages: languages);

  /// A copy with other ratings and extra details (Part 7 step 3): its own, and its series'.
  VideoItem withInfo(VideoInfo? info) => _copy(info: info, showInfo: showInfo);
  VideoItem withShowInfo(VideoInfo? showInfo) => _copy(info: info, showInfo: showInfo);

  VideoItem _copy({required VideoInfo? info, required VideoInfo? showInfo, VideoLanguages? languages}) => VideoItem(
        id: id,
        path: path,
        title: title,
        collection: collection,
        category: category,
        season: season,
        episode: episode,
        subSeason: subSeason,
        part: part,
        seasonTitle: seasonTitle,
        extra: extra,
        specialTitle: specialTitle,
        year: year,
        genre: genre,
        description: description,
        duration: duration,
        width: width,
        height: height,
        modifiedMs: modifiedMs,
        sizeBytes: sizeBytes,
        thumb: thumb,
        cover: cover,
        seasonCover: seasonCover,
        backdrop: backdrop,
        info: info,
        showInfo: showInfo,
        subtitles: subtitles,
        addedMs: addedMs,
        scan: scan,
        showPlot: showPlot,
        nfoMs: nfoMs,
        videoCodec: videoCodec,
        setName: setName,
        languages: languages ?? this.languages,
      );

  /// A copy marked special with [title] (0.1.66), or not special when null.
  VideoItem withSpecial(String? title) =>
      title == specialTitle ? this : _with(specialTitle: title, clear: title == null ? const {'specialTitle'} : const {});

  /// A copy with [genre] (4 Nov 2026: a video with none takes its collection's).
  VideoItem withGenre(String genre) => _with(genre: genre);

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'collection': collection,
        if (category != null) 'category': category,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        if (subSeason != null) 'subSeason': subSeason,
        if (part != null) 'part': part,
        if (seasonTitle != null) 'seasonTitle': seasonTitle,
        if (extra) 'extra': true,
        if (year != null) 'year': year,
        if (genre != null) 'genre': genre,
        if (description != null) 'description': description,
        'durationMs': duration.inMilliseconds,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (modifiedMs != null) 'modifiedMs': modifiedMs,
        if (sizeBytes != null) 'sizeBytes': sizeBytes,
        if (thumb != null) 'thumb': thumb,
        if (cover != null) 'cover': cover,
        if (seasonCover != null) 'seasonCover': seasonCover,
        if (backdrop != null) 'backdrop': backdrop,
        if (info != null) 'info': info!.toJson(),
        if (showInfo != null) 'showInfo': showInfo!.toJson(),
        if (subtitles.isNotEmpty) 'subtitles': subtitles,
        if (addedMs != null) 'addedMs': addedMs,
        if (scan != 0) 'scan': scan,
        if (showPlot != null) 'showPlot': showPlot,
        if (nfoMs != null) 'nfoMs': nfoMs,
        if (videoCodec != null) 'videoCodec': videoCodec,
        if (setName != null) 'setName': setName,
        if (languages != null) 'langs': languages!.toJson(),
      };

  /// Reads one back from videos.json. Throws on a wrong shape (the model skips that entry).
  factory VideoItem.fromJson(Map<String, dynamic> j) {
    final path = j['path'] as String;
    return VideoItem(
      id: (j['id'] as String?) ?? idFor(path),
      path: path,
      title: (j['title'] as String?) ?? p.basenameWithoutExtension(path),
      collection: (j['collection'] as String?) ?? p.basename(p.dirname(path)),
      category: j['category'] as String?,
      season: j['season'] as int?,
      episode: j['episode'] as int?,
      subSeason: j['subSeason'] as int?,
      part: j['part'] as String?,
      seasonTitle: j['seasonTitle'] as String?,
      extra: (j['extra'] as bool?) ?? false,
      year: j['year'] as int?,
      genre: j['genre'] as String?,
      description: j['description'] as String?,
      duration: Duration(milliseconds: (j['durationMs'] as int?) ?? 0),
      width: j['width'] as int?,
      height: j['height'] as int?,
      modifiedMs: j['modifiedMs'] as int?,
      sizeBytes: j['sizeBytes'] as int?,
      thumb: j['thumb'] as String?,
      cover: j['cover'] as String?,
      seasonCover: j['seasonCover'] as String?,
      backdrop: j['backdrop'] as String?,
      info: VideoInfo.fromJson(j['info']),
      showInfo: VideoInfo.fromJson(j['showInfo']),
      subtitles: (j['subtitles'] as List? ?? const []).cast<String>(),
      addedMs: j['addedMs'] as int?,
      scan: (j['scan'] as int?) ?? 0,
      showPlot: j['showPlot'] as String?,
      nfoMs: j['nfoMs'] as int?,
      videoCodec: j['videoCodec'] as String?,
      setName: j['setName'] as String?,
      languages: VideoLanguages.fromJson(j['langs']),
    );
  }

  @override
  bool operator ==(Object other) => other is VideoItem && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// The user's changes to a video's details. Null means "use what the file says".
class VideoEdit {
  final String? title;
  final String? collection;
  final String? category;
  final int? season;
  final int? episode;

  /// The season's sub number (season 1.2 → 2).
  final int? subSeason;
  final int? year;
  final String? genre;
  final String? description;

  /// Details the user emptied on purpose ('year', 'genre', 'description', 'category', 'season',
  /// 'episode', 'subSeason', and since 10 Dec 2026 'collection').
  final Set<String> cleared;

  /// Changes to its ratings and extra details (Part 7 step 3, 12 Dec 2026).
  final InfoEdit? info;

  const VideoEdit({
    this.title,
    this.collection,
    this.category,
    this.season,
    this.episode,
    this.subSeason,
    this.year,
    this.genre,
    this.description,
    this.cleared = const {},
    this.info,
  });

  bool get isEmpty =>
      title == null &&
      collection == null &&
      category == null &&
      season == null &&
      episode == null &&
      subSeason == null &&
      year == null &&
      genre == null &&
      description == null &&
      cleared.isEmpty &&
      (info?.isEmpty ?? true);

  /// The video as the user wants to see it. An emptied collection (10 Dec 2026): a film (no
  /// season or episode) stands on its own under its title; an episode goes under [noCollectionName].
  VideoItem applyTo(VideoItem v) {
    var out = _applyDetails(v);
    if (info case final i? when !i.isEmpty) out = out.withInfo(i.apply(out.info));
    if (!cleared.contains('collection')) return out;
    return out._with(collection: out.season == null && out.episode == null ? out.title : noCollectionName);
  }

  VideoItem _applyDetails(VideoItem v) => v._with(
        title: title,
        collection: collection,
        category: category,
        season: season,
        episode: episode,
        subSeason: subSeason,
        year: year,
        genre: genre,
        description: description,
        // Given a season or episode number, an extra becomes an episode like the others.
        extra: season != null || episode != null ? false : null,
        clear: cleared,
      );

  /// This edit with some details changed on top (null = keep this edit's own value). A value set
  /// here is no longer "cleared"; names in [clear] become cleared.
  VideoEdit merge({
    String? title,
    String? collection,
    String? category,
    int? season,
    int? episode,
    int? subSeason,
    int? year,
    String? genre,
    String? description,
    Set<String> clear = const {},
    InfoEdit? info,
  }) {
    final set = {
      if (collection != null) 'collection',
      if (category != null) 'category',
      if (season != null) 'season',
      if (episode != null) 'episode',
      if (subSeason != null) 'subSeason',
      if (year != null) 'year',
      if (genre != null) 'genre',
      if (description != null) 'description',
    };
    return VideoEdit(
      title: title ?? this.title,
      collection: clear.contains('collection') ? null : (collection ?? this.collection),
      category: clear.contains('category') ? null : (category ?? this.category),
      season: clear.contains('season') ? null : (season ?? this.season),
      episode: clear.contains('episode') ? null : (episode ?? this.episode),
      subSeason: clear.contains('subSeason') ? null : (subSeason ?? this.subSeason),
      year: clear.contains('year') ? null : (year ?? this.year),
      genre: clear.contains('genre') ? null : (genre ?? this.genre),
      description: clear.contains('description') ? null : (description ?? this.description),
      cleared: {for (final c in cleared) if (!set.contains(c)) c, ...clear},
      info: info ?? this.info,
    );
  }

  /// The edit that turns [original] into the details typed in the editor: only what differs from
  /// the file is kept, and an emptied detail is remembered as cleared.
  static VideoEdit fromForm(
    VideoItem original, {
    required String title,
    required String collection,
    required int? year,
    required String genre,
    required String description,
    int? season,
    int? episode,
    int? subSeason,
    bool seasonKnown = false,
    InfoEdit? info,
  }) {
    String? differs(String typed, String? was) {
      final t = typed.trim();
      return t.isEmpty || t == (was ?? '') ? null : t;
    }

    final g = genre.trim(), d = description.trim();
    return VideoEdit(
      title: title.trim().isEmpty ? null : differs(title, original.title),
      collection: collection.trim().isEmpty ? null : differs(collection, original.collection),
      year: year == original.year ? null : year,
      genre: differs(g, original.genre),
      description: differs(d, original.description),
      season: !seasonKnown || season == original.season ? null : season,
      episode: !seasonKnown || episode == original.episode ? null : episode,
      subSeason: !seasonKnown || season == null || subSeason == original.subSeason ? null : subSeason,
      cleared: {
        // 10 Dec 2026: an emptied collection stays empty (it used to go back to the file's).
        if (collection.trim().isEmpty && original.collection.isNotEmpty) 'collection',
        if (year == null && original.year != null) 'year',
        if (g.isEmpty && original.genre != null) 'genre',
        if (d.isEmpty && original.description != null) 'description',
        if (seasonKnown && season == null && original.season != null) 'season',
        if (seasonKnown && episode == null && original.episode != null) 'episode',
        if (seasonKnown && season != null && subSeason == null && original.subSeason != null) 'subSeason',
      },
      info: info == null || info.isEmpty ? null : info,
    );
  }

  Map<String, dynamic> toJson() => {
        if (title != null) 'title': title,
        if (collection != null) 'collection': collection,
        if (category != null) 'category': category,
        if (season != null) 'season': season,
        if (episode != null) 'episode': episode,
        if (subSeason != null) 'subSeason': subSeason,
        if (year != null) 'year': year,
        if (genre != null) 'genre': genre,
        if (description != null) 'description': description,
        if (cleared.isNotEmpty) 'cleared': cleared.toList()..sort(),
        if (info case final i? when !i.isEmpty) 'info': i.toJson(),
      };

  factory VideoEdit.fromJson(Map<String, dynamic> j) => VideoEdit(
        title: j['title'] as String?,
        collection: j['collection'] as String?,
        category: j['category'] as String?,
        season: j['season'] as int?,
        episode: j['episode'] as int?,
        subSeason: j['subSeason'] as int?,
        year: j['year'] as int?,
        genre: j['genre'] as String?,
        description: j['description'] as String?,
        cleared: {...(j['cleared'] as List? ?? const []).cast<String>()},
        info: InfoEdit.fromJson(j['info']),
      );
}

/// How far into a video the user got.
class VideoPlace {
  final Duration position;
  final bool watched;

  /// When this was last changed (ms since 1970), for "Continue watching" order and merging backups.
  final int updatedMs;

  const VideoPlace({required this.position, this.watched = false, required this.updatedMs});

  /// 0 to 1, for the bar under a thumbnail.
  double progress(Duration total) =>
      total <= Duration.zero ? 0 : (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);

  /// Started but not finished.
  bool get inProgress => !watched && position > const Duration(seconds: 5);

  Map<String, dynamic> toJson() => {
        'positionMs': position.inMilliseconds,
        if (watched) 'watched': true,
        'updatedMs': updatedMs,
      };

  factory VideoPlace.fromJson(Map<String, dynamic> j) => VideoPlace(
        position: Duration(milliseconds: (j['positionMs'] as int?) ?? 0),
        watched: (j['watched'] as bool?) ?? false,
        updatedMs: (j['updatedMs'] as int?) ?? 0,
      );
}

/// Where an episode whose collection was emptied on purpose is listed (10 Dec 2026).
const noCollectionName = 'No collection';

/// A collection of videos, like an album: a series, a film, a folder of home videos.
class VideoCollection {
  final String name;

  /// In watching order: seasons, then named parts, then specials, then extras (see [groups]).
  final List<VideoItem> videos;
  final String? category;
  final int? year;
  final String? genre;

  /// The user's description of the collection (Edit collection).
  final String? description;

  /// A poster picture from the collection's folder, if there is one.
  final String? cover;

  const VideoCollection({
    required this.name,
    required this.videos,
    this.category,
    this.year,
    this.genre,
    this.description,
    this.cover,
    String? key,
  }) : _key = key;

  /// The key it's kept under when it isn't just its name's (a film split off from another film
  /// with the same name, `film_split.dart`, 10 Dec 2026).
  final String? _key;

  /// Every genre its videos have, the commonest first (ties in the order they first come), or
  /// the collection's own [genre] split up when none of them has one.
  List<String> get genres {
    final counts = <String, int>{};
    final spelling = <String, String>{};
    for (final v in videos) {
      for (final g in v.genres) {
        final k = g.toLowerCase();
        spelling.putIfAbsent(k, () => g);
        counts[k] = (counts[k] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return genresIn(genre);
    final order = counts.keys.toList();
    final keys = [...order]..sort((a, b) {
        final c = counts[b]!.compareTo(counts[a]!);
        return c != 0 ? c : order.indexOf(a).compareTo(order.indexOf(b));
      });
    return [for (final k in keys) spelling[k]!];
  }

  /// What favourites, descriptions, pictures, track choices and film collections are kept
  /// under: the lower-case name, or for a film that shares its name with another film, the name
  /// and its folder's stamp ("dune#1a2b3c4d"; `state/film_split.dart`, 10 Dec 2026).
  String get key => _key ?? keyFor(name);

  /// What a quick link to it holds: its name, as before, or a split film's own key.
  String get linkId => _key ?? name;
  static String keyFor(String name) => name.trim().toLowerCase();

  /// Episodes and films, not extras.
  List<VideoItem> get main => [for (final v in videos) if (!v.extra) v];

  Duration get totalDuration => videos.fold(Duration.zero, (a, v) => a + v.duration);

  /// The newest "added" time among its videos.
  int get addedMs => videos.fold<int>(0, (m, v) => (v.addedMs ?? 0) > m ? (v.addedMs ?? 0) : m);

  /// The videos split into headed groups, in order: "Season 1"…, named parts, the rest
  /// ("Episodes"), "Specials", "Extras". One group with no heading when there's only one.
  List<(String?, List<VideoItem>)> get groups {
    final out = <String, List<VideoItem>>{};
    for (final v in videos) {
      (out[groupOf(v)] ??= []).add(v);
    }
    if (out.length == 1) return [(null, out.values.single)];
    return [for (final e in out.entries) (e.key, e.value)];
  }

  /// The heading a video is listed under on the collection's page.
  static String groupOf(VideoItem v) {
    if (v.extra) return 'Extras';
    // A season the user marked special (0.1.66): under its own title. Seasons given the same
    // title are listed together.
    if (v.specialTitle case final t?) return t;
    if (v.season == 0) return 'Specials';
    if (v.season != null) return 'Season ${v.seasonLabel}';
    return v.part ?? 'Episodes';
  }
}

/// The genres in a genre line (4 Nov 2026): split at commas, semicolons, "|" and " / ", trimmed,
/// each once (whatever its case). "Action & Adventure" stays one genre.
List<String> genresIn(String? text) {
  if (text == null || text.trim().isEmpty) return const [];
  final seen = <String>{};
  return [
    for (final part in text.split(RegExp(r'\s*(?:[,;|]|\s/\s)\s*')))
      if (part.trim().isNotEmpty && seen.add(part.trim().toLowerCase())) part.trim(),
  ];
}

/// [genres] as one line, the way they're shown and saved ("Comedy, Drama"); null for none.
String? genreLine(Iterable<String> genres) {
  final list = genresIn(genres.join(', '));
  return list.isEmpty ? null : list.join(', ');
}

/// "1", or "1.2" for a season with a sub number.
String seasonText(int season, int? subSeason) => subSeason == null ? '$season' : '$season.$subSeason';

/// The order videos are listed in within a collection: seasons (by number), then named parts
/// and loose episodes (in folder order), then specials, then extras; within each by episode
/// number, then title.
List<VideoItem> sortForCollection(Iterable<VideoItem> videos) {
  final list = videos.toList();
  // Where each part / "Episodes" group starts in folder order.
  final partStart = <String, String>{};
  for (final v in list) {
    final g = VideoCollection.groupOf(v);
    final seen = partStart[g];
    if (seen == null || v.path.compareTo(seen) < 0) partStart[g] = v.path;
  }
  // Seasons the user marked special (0.1.66) go with the specials, after the normal seasons:
  // Season 0's "Specials" first, then the marked ones by season number.
  int rank(VideoItem v) =>
      v.extra ? 3 : v.season == 0 || v.specialTitle != null ? 2 : v.season != null ? 0 : 1;
  list.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    if (r != 0) return r;
    if (rank(a) == 2 && (a.season ?? -1) != (b.season ?? -1)) return (a.season ?? -1).compareTo(b.season ?? -1);
    if (rank(a) == 2 && a.subSeason != b.subSeason) return (a.subSeason ?? -1).compareTo(b.subSeason ?? -1);
    if (rank(a) == 0 && a.season != b.season) return a.season!.compareTo(b.season!);
    // Season 1, then 1.1, 1.2… (a plain season before its sub numbers).
    if (rank(a) == 0 && a.subSeason != b.subSeason) return (a.subSeason ?? -1).compareTo(b.subSeason ?? -1);
    if (rank(a) == 1) {
      final ga = VideoCollection.groupOf(a), gb = VideoCollection.groupOf(b);
      if (ga != gb) return partStart[ga]!.toLowerCase().compareTo(partStart[gb]!.toLowerCase());
    }
    final ea = a.episode, eb = b.episode;
    if (ea != null && eb != null && ea != eb) return ea.compareTo(eb);
    if (ea != null && eb == null) return -1;
    if (ea == null && eb != null) return 1;
    final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return t != 0 ? t : a.path.compareTo(b.path);
  });
  return list;
}

/// Which audio and subtitle track to pick for a collection's videos (remembered from the last
/// choice made while watching one of them). Matched by language, then by title.
class TrackPick {
  /// Turned off.
  final bool off;
  final String? language;
  final String? title;
  const TrackPick({this.off = false, this.language, this.title});

  static const none = TrackPick(off: true);

  Map<String, dynamic> toJson() => {if (off) 'off': true, if (language != null) 'language': language, if (title != null) 'title': title};

  factory TrackPick.fromJson(Map<String, dynamic> j) =>
      TrackPick(off: (j['off'] as bool?) ?? false, language: j['language'] as String?, title: j['title'] as String?);
}

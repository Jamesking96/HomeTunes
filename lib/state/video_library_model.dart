// Videos (0.1.40): the Videos tab's live data.
//
// Owns videos.json: the videos found in the video folders (VideoItem), the user's edits to their
// details (VideoEdit) and how far into each one they got (VideoPlace). The folders themselves
// are a setting in LibraryModel (videoFolders, in settings.json, shown on Settings › Folders &
// scanning); this model listens to LibraryModel and scans when a folder is added, and drops a
// removed folder's videos straight away. After each scan it makes the missing thumbnails in the
// background (services/video_thumbnails.dart), one video at a time.
// Like LibraryModel, a folder that can't be reached (unplugged drive) keeps its videos as they were.
import 'dart:async';
import 'dart:io';
import 'dart:math' show Random;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/video_group.dart';
import '../models/video_item.dart';
import '../models/video_segments.dart';
import '../services/music_permission.dart';
import '../services/path_safety.dart';
import '../services/preview_sheets.dart';
import '../services/storage.dart';
import '../services/video_names.dart' show describeVideoPath, videoCategoryNames;
import '../services/video_genre_lookup.dart';
import '../services/video_rating_lookup.dart';
import '../services/track_matching.dart' show matchMovedVideos;
import '../services/video_nfo.dart';
import '../services/video_scanner.dart';
import '../services/video_thumbnails.dart';
import 'book_index.dart' show isInside;
import 'library_model.dart';
import 'media_folders.dart';
import 'custom_art_store.dart';
import 'remote_videos.dart';
import 'video_filters.dart';
import 'video_group_suggestions.dart';
import 'film_split.dart';
import 'video_groups.dart';
import 'video_shuffle.dart';
import 'video_types.dart' show collectionType;

class VideoLibraryModel extends ChangeNotifier {
  /// Where the shared part is kept: the videos found and the genres found online.
  final Storage storage;

  /// Where the person's own part is kept (Profiles plan, phase 0): their edits and their places.
  /// With profiles off it's the same folder as [storage]. Changes when someone else is picked
  /// ([usePersonal], phase 1).
  Storage personal;
  final LibraryModel library;

  /// The data file this model owns: since 0.2.13 the shared part only (the videos found, the
  /// genres found online, the .nfo switch).
  static const fileName = 'videos.json';

  /// The person's edits (0.2.13; were in [fileName]): edits, chosen pictures and posters, picture
  /// shapes, season titles, special seasons, collection descriptions.
  static const editsFileName = 'video_edits.json';
  static const editKeys = {'edits', 'pictures', 'posters', 'backdrops', 'shapes', 'collectionShapes', 'seasonTitles', 'specialSeasons', 'descriptions', 'showInfoEdits'};

  /// The person's places (0.2.13; were in [fileName]): places and watched, favourite collections,
  /// speeds, shuffle choices, audio and subtitle choices.
  static const placesFileName = 'video_places.json';
  static const placeKeys = {'places', 'favourites', 'speeds', 'shuffle', 'trackChoices'};

  /// Makes thumbnails after a scan. Null (no thumbnails) unless main.dart sets one: tests have
  /// no video engine.
  VideoThumbnailer? thumbnailer;

  /// Whether video files may be read (Android's "Photos and videos"). Replaceable for tests.
  Future<MusicAccess> Function() checkAccess = MusicPermission.checkVideos;

  /// Whether a folder can be listed right now. Replaceable for tests.
  Future<bool> Function(String folder) folderReachable = canListFolder;

  final VideoScanner _scanner = VideoScanner();

  VideoLibraryModel(this.storage, this.library, {Storage? personal}) : personal = personal ?? storage {
    _knownFolders = List.of(library.videoFolders);
    _knownHidden = _hiddenKey();
    library.addListener(_onLibraryChanged);
    // The usual picture shapes are in Settings › Videos, which LibraryModel doesn't pass on
    // (refactor phase 9).
    library.settings.video.addListener(_onLibraryChanged);
    // "Find video genres online" switched on: look up what's missing (4 Nov 2026).
    library.settings.online.addListener(_scheduleGenreLookup);
    // And ratings (Part 7 step 4).
    library.settings.online.addListener(_scheduleRatingLookup);
  }

  // What the scan found (the files' own details), the user's edits and places, by video id.
  List<VideoItem> _scanned = [];

  // Videos from servers (0.2.1), kept up to date by [remote]'s owner (state/server_videos.dart),
  // which saves them in its own file. Scans never touch them, their places or their edits.
  List<VideoItem> _remote = [];

  /// What brings in server videos and plays them (null: no servers; tests).
  RemoteVideoSource? remote;

  /// Whether [v] comes from a server.
  static bool isServerVideo(VideoItem v) => isRemoteVideoId(v.id);

  /// The name of the server [v] comes from, or null for a file of your own.
  String? serverNameOf(VideoItem v) => isServerVideo(v) ? remote?.serverNameOf(v) : null;

  /// Replaces the videos that come from server [serverKey] (after it syncs). [places] are where
  /// the server says you got to in each: each one is used when it's newer than the one here.
  /// Places and edits of videos that are no longer there are kept, for if they come back (0.2.30:
  /// leaving out a library, or a read that missed some, lost them for good).
  void setServerVideos(String serverKey, List<VideoItem> list, {Map<String, VideoPlace> places = const {}}) {
    final prefix = 'jf:$serverKey:';
    _remote = [for (final v in _remote) if (!v.id.startsWith(prefix)) v, ...list];
    for (final e in places.entries) {
      final mine = _places[e.key];
      if (mine == null || e.value.updatedMs > mine.updatedMs) _places[e.key] = e.value;
    }
    _rebuild();
    _saveSoon();
  }

  /// Just the places from a server read whose videos didn't change (0.2.12): each is used when
  /// it's newer than the one here. Screens are told, and the file saved, only if one was. (A
  /// re-read used to go through [setServerVideos] every time: every video sorted and grouped
  /// again and every video screen rebuilt, about a second on the test TV.)
  void applyServerPlaces(Map<String, VideoPlace> places) {
    var changed = false;
    for (final e in places.entries) {
      final mine = _places[e.key];
      if (mine == null || e.value.updatedMs > mine.updatedMs) {
        if (mine != null && mine.position == e.value.position && mine.watched == e.value.watched) continue;
        _places[e.key] = e.value;
        changed = true;
      }
    }
    if (!changed) return;
    notifyListeners();
    _saveSoon();
  }

  /// The server had these marked as watched and now doesn't (0.2.30: marked not watched on another
  /// device): not watched here either, at the place the server gives (null: the beginning).
  void serverSaysNotWatched(Map<String, VideoPlace?> list) {
    var changed = false;
    for (final e in list.entries) {
      if (!(_places[e.key]?.watched ?? false)) continue;
      final theirs = e.value;
      theirs == null ? _places.remove(e.key) : _places[e.key] = theirs;
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    _saveSoon();
  }

  /// Takes away every video from server [serverKey] (it was removed or switched off for videos).
  /// With [forget], their places and edits go too.
  void removeServerVideos(String serverKey, {bool forget = false}) {
    final prefix = 'jf:$serverKey:';
    _remote = [for (final v in _remote) if (!v.id.startsWith(prefix)) v];
    if (forget) {
      _places.removeWhere((id, _) => id.startsWith(prefix));
      _edits.removeWhere((id, _) => id.startsWith(prefix));
    }
    _rebuild();
    _saveSoon();
  }

  /// The videos from server [serverKey], as the server gave them (before the user's edits).
  List<VideoItem> serverVideosOf(String serverKey) => [for (final v in _remote) if (v.id.startsWith('jf:$serverKey:')) v];

  Map<String, VideoEdit> _edits = {};
  Map<String, VideoPlace> _places = {};

  /// Every video with the user's edits laid over it, A–Z by title.
  List<VideoItem> videos = const [];
  Map<String, VideoItem> _byId = {};
  Map<String, VideoItem> _rawById = {};

  /// A scan is running.
  bool busy = false;

  /// What's happening now ("Looking for videos…"), or null.
  String? status;

  /// Why the last scan couldn't finish, or null.
  String? error;

  /// Video folders that couldn't be reached at the last scan; their videos are kept.
  List<String> offlineFolders = [];

  late List<String> _knownFolders;

  // ---- reading ----

  VideoItem? byId(String id) => _byId[id];

  /// The video as the file has it, before the user's edits (the editor shows these).
  VideoItem? rawById(String id) => _rawById[id];

  VideoEdit? editOf(String id) => _edits[id];
  VideoPlace? placeOf(String id) => _places[id];
  Map<String, VideoPlace> get places => Map.unmodifiable(_places);

  /// Started and not finished, most recently watched first.
  List<VideoItem> get continueWatching {
    final list = [for (final v in videos) if (_places[v.id]?.inProgress ?? false) v];
    list.sort((a, b) => _places[b.id]!.updatedMs.compareTo(_places[a.id]!.updatedMs));
    return list;
  }

  /// Every collection name, A–Z (for the editor's suggestions).
  List<String> get collectionNames => [for (final c in collections) c.name];

  /// The collections (like albums), A–Z by name, each with its videos in watching order.
  List<VideoCollection> collections = const [];
  Map<String, VideoCollection> _collectionByKey = {};

  /// The collection with the key [nameOrKey] (a split film's own key, 10 Dec 2026), or called
  /// [nameOrKey] (any case). A split film's key whose film now has the name to itself finds it
  /// under its name (an old quick link or kept-offline entry).
  VideoCollection? collectionNamed(String nameOrKey) {
    final found = _collectionByKey[nameOrKey] ?? _collectionByKey[VideoCollection.keyFor(nameOrKey)];
    if (found != null) return found;
    final stamp = _filmStamp.firstMatch(nameOrKey);
    if (stamp == null) return null;
    final alone = _collectionByKey[nameOrKey.substring(0, stamp.start)];
    return alone != null && isFilm(alone) ? alone : null;
  }

  static final _filmStamp = RegExp(r'#[0-9a-f]{8}(?:-\d+)?$');

  /// The collection a video is in.
  VideoCollection? collectionOf(VideoItem v) => collectionNamed(keyOf(v));

  /// Each video's collection key (10 Dec 2026): its collection name's key, or for a film that
  /// shares its name with another film, its own (`film_split.dart`).
  Map<String, String> _keyOfVideo = {};

  /// The key of the collection [v] is in. Use it (not [VideoItem.collection]) to find or open
  /// its collection, or anything kept for it.
  String keyOf(VideoItem v) => _keyOfVideo[v.id] ?? VideoCollection.keyFor(v.collection);

  /// [nameOrKey] as a collection key: itself when a collection has it as its key, else the
  /// name's key.
  String _keyFrom(String nameOrKey) =>
      _collectionByKey.containsKey(nameOrKey) ? nameOrKey : VideoCollection.keyFor(nameOrKey);

  /// Told when a collection's key moves (films split apart, or a split film has its name to itself
  /// again): main.dart moves quick links and things kept offline.
  void Function(String from, List<String> to)? onCollectionKeysMoved;

  // ---- film collections (8 Nov 2026; plan: docs/ai-context/07_FILM_COLLECTIONS_PLAN.md) ----

  /// The user's own groups of films ("Pokémon", "James Bond"), shared by every profile.
  late final VideoGroups groups = VideoGroups(changed: () {
    notifyListeners();
    _save();
    onGroupsChanged?.call();
  });

  // ---- sharing collections through Jellyfin (9 Nov 2026; docs/ai-context/09_COLLECTION_SHARING_PLAN.md) ----

  /// "Share film collections through Jellyfin" (Settings › Servers; on unless turned off). For
  /// the device, kept in the shared videos.json.
  bool shareGroups = true;

  Future<void> setShareGroups(bool on) async {
    if (shareGroups == on) return;
    shareGroups = on;
    notifyListeners();
    await _save();
    if (on) onGroupsChanged?.call();
  }

  /// Told after any change to the collections (ServerVideosModel shares them a moment later).
  void Function()? onGroupsChanged;

  /// How sharing went with each server (server key → its name, how many are shared, what's wrong).
  final Map<String, ({String server, int shared, String? problem})> sharing = {};

  void setSharing(String serverKey, ({String server, int shared, String? problem})? how) {
    if (how == null) {
      if (sharing.remove(serverKey) == null) return;
    } else {
      final was = sharing[serverKey];
      if (was == how) return;
      sharing[serverKey] = how;
    }
    notifyListeners();
  }

  /// The servers [g] is shared through ("Den").
  List<String> sharedThrough(VideoGroup g) => [
        for (final k in g.links.keys) ?sharing[k]?.server,
      ];

  /// The films from server [serverKey], by their id there.
  Map<String, VideoCollection> serverFilms(String serverKey) {
    final prefix = 'jf:$serverKey:';
    return {
      for (final c in collections)
        if (isFilm(c) && c.main.single.id.startsWith(prefix)) c.main.single.id.substring(prefix.length): c,
    };
  }

  /// A film or show by its key.
  VideoCollection? collectionByKey(String key) => _collectionByKey[key];

  /// [g]'s films that are here now, in its order.
  List<VideoCollection> filmsIn(VideoGroup g) => groups.films(g, (k) => _collectionByKey[k]);

  /// The shows and films that aren't in any group: what "Suggested collections" looks through.
  /// (Until 23 Dec 2026 the Collections tab only listed these after the groups; now it lists
  /// every show and film, so putting a film in a collection doesn't take it out of the list.)
  List<VideoCollection> get ungrouped =>
      groups.isEmpty ? collections : [for (final c in collections) if (!groups.contains(c.key)) c];

  /// The film to watch next in [g]: the first one started and not finished, else the first not
  /// watched, in its order. Null when every one is watched.
  VideoCollection? nextInGroup(VideoGroup g) {
    final films = filmsIn(g);
    bool watched(VideoCollection c) => c.main.every((v) => _places[v.id]?.watched ?? false);
    return films.where((c) => c.main.any((v) => _places[v.id]?.inProgress ?? false)).firstOrNull ??
        films.where((c) => !watched(c)).firstOrNull;
  }

  // ---- suggested film collections (step 5, 9 Nov 2026) ----

  /// The video servers' own collections (set by ServerVideosModel); null with no server.
  Future<List<ServerFilmSet>> Function()? serverFilmSets;

  /// Suggestion names the user said "No thanks" to (any case), shared like the groups.
  Set<String> _dismissedSuggestions = {};

  /// The suggestions from the films' .nfo files and similar names (straight away).
  List<GroupSuggestion> get localSuggestions =>
      suggestGroups(collections: collections, groups: groups, dismissed: _dismissedSuggestions);

  /// Every suggestion, the server's own collections too (asks each video server).
  Future<List<GroupSuggestion>> groupSuggestions() async {
    List<ServerFilmSet> sets = const [];
    try {
      sets = await serverFilmSets?.call() ?? const [];
    } catch (_) {
      // Away: the others still show.
    }
    return suggestGroups(collections: collections, groups: groups, serverSets: sets, dismissed: _dismissedSuggestions);
  }

  /// Yes to [s]: makes the collection [name] (or adds to the one named the same) with [films].
  VideoGroup acceptSuggestion(GroupSuggestion s, Iterable<VideoCollection> films, {String? name}) {
    final into = s.into == null ? null : groups.byId(s.into!.id);
    if (into != null) {
      groups.add(into, films);
      return into;
    }
    final g = groups.create(name ?? s.name, films);
    // One of the server's own collections: shared as that one (9 Nov 2026), not made again.
    if (s.link case final l?) groups.link(g, l.server, l.id);
    return g;
  }

  /// "No thanks" to [s]: not suggested again.
  Future<void> dismissSuggestion(GroupSuggestion s) async {
    if (!_dismissedSuggestions.add(s.dismissKey)) return;
    notifyListeners();
    await _save();
  }

  /// Suggestions said "No thanks" to are offered again.
  Future<void> undismissSuggestions() async {
    if (_dismissedSuggestions.isEmpty) return;
    _dismissedSuggestions = {};
    notifyListeners();
    await _save();
  }

  bool get hasDismissedSuggestions => _dismissedSuggestions.isNotEmpty;

  /// How many of [g]'s films are watched.
  int watchedInGroup(VideoGroup g) =>
      filmsIn(g).where((c) => c.main.every((v) => _places[v.id]?.watched ?? false)).length;

  bool _disposed = false;

  // Favourite collections, descriptions the user wrote for collections, and the audio /
  // subtitle choice last made in each, all by collection key (lower-case name).
  Set<String> _favourites = {};
  Map<String, String> _descriptions = {};

  /// A show's ratings and extra details as the user changed them (Part 7 step 3), by collection
  /// key; put on its videos' series details when they're grouped. A film's are on its video's edit.
  Map<String, InfoEdit> _showInfoEdits = {};
  Map<String, ({TrackPick? audio, TrackPick? subtitles})> _trackChoices = {};

  bool isFavourite(VideoCollection c) => _favourites.contains(c.key);

  // ---- genres found online (4 Nov 2026) ----
  // A collection with no genre anywhere (files, .nfo, server, the user's edits) is looked up
  // online (services/video_genre_lookup.dart), at most once a month when nothing was found. What's
  // found is kept here by collection key, apart from the videos, and laid under the user's edits
  // in [_rebuild]: it fills only videos with no genre that the user didn't empty on purpose.

  /// Looks genres up online; null (none: tests) unless main.dart sets one.
  VideoGenreLookup? genreLookup;

  /// Genres found online by collection key: the genre line, or null when nothing was found
  /// (with when it was tried).
  Map<String, ({String? genre, String? source, int at})> _foundGenres = {};

  /// The genres found online for [c] ("Comedy, Drama"), and where from; null when none.
  ({String genre, String? source})? foundGenreOf(VideoCollection c) {
    final f = _foundGenres[c.key];
    return f?.genre == null ? null : (genre: f!.genre!, source: f.source);
  }

  /// How long "nothing found" is kept before trying again.
  static const genreRetryAfter = Duration(days: 30);

  /// How long to leave a collection whose look-up couldn't reach a service (no internet).
  static const genreFailedWait = Duration(hours: 1);

  /// How long after a change the automatic look-ups start (scans and syncs come in bursts).
  static Duration genreLookupDelay = const Duration(seconds: 10);

  final Map<String, DateTime> _genreFailedAt = {};
  Timer? _genreTimer;
  bool _genreRunning = false;

  /// Whether automatic look-ups are switched on (Settings › Online lookups).
  bool get _genresOnline => genreLookup != null && library.settings.online.onlineVideoGenres;

  /// Looks up genres for [name] now, for the editors' "Look up online" (nothing is saved; the
  /// editor puts what's found in its box). [year] picks between remakes.
  Future<GenreFind> findGenresOnline(String name, {String? type, int? year}) async {
    final lookup = genreLookup ?? VideoGenreLookup();
    return lookup.find(name, type: type, year: year);
  }

  /// The collections to look up now: no genre at all, not tried lately.
  List<VideoCollection> _genreCandidates() {
    final now = DateTime.now();
    return [
      for (final c in collections)
        if (c.genres.isEmpty &&
            // Every video's genre emptied by the user: they want none.
            !c.videos.every((v) => _edits[v.id]?.cleared.contains('genre') ?? false) &&
            // A folder of home videos ("Birthday 2019") isn't a show or a film: only collections
            // with a type, a season or a year are looked up.
            (collectionType(c) != null || c.year != null || c.videos.any((v) => v.season != null)) &&
            (_foundGenres[c.key] == null ||
                (_foundGenres[c.key]!.genre == null &&
                    now.difference(DateTime.fromMillisecondsSinceEpoch(_foundGenres[c.key]!.at)) > genreRetryAfter)) &&
            (_genreFailedAt[c.key] == null || now.difference(_genreFailedAt[c.key]!) > genreFailedWait))
          c,
    ];
  }

  void _scheduleGenreLookup() {
    if (!_genresOnline || _genreRunning || _genreTimer != null) return;
    _genreTimer = Timer(genreLookupDelay, () {
      _genreTimer = null;
      unawaited(lookUpMissingGenres());
    });
  }

  /// Looks up every collection with no genre, one at a time (a second apart, to be kind to the
  /// services). Finishes early when the switch is turned off.
  Future<void> lookUpMissingGenres({Duration gap = const Duration(seconds: 1)}) async {
    if (!_genresOnline || _genreRunning) return;
    _genreRunning = true;
    var unshown = 0;
    try {
      for (final c in _genreCandidates()) {
        if (!_genresOnline || _disposed) break;
        final GenreFind found;
        try {
          found = await genreLookup!.find(c.name, type: collectionType(c), year: c.year);
        } catch (_) {
          _genreFailedAt[c.key] = DateTime.now();
          continue;
        }
        if (_disposed) break;
        if (!found.found && found.incomplete) {
          _genreFailedAt[c.key] = DateTime.now();
        } else {
          _foundGenres[c.key] = (
            genre: genreLine(found.genres),
            source: found.source,
            at: DateTime.now().millisecondsSinceEpoch,
          );
          // 0.2.12: shown a batch at a time, not one rebuild of every video per genre found.
          if (found.found && ++unshown >= genresShownEvery) {
            unshown = 0;
            _rebuild(lookUp: false);
          }
          _saveSoon();
        }
        if (gap > Duration.zero) await Future<void>.delayed(gap);
      }
    } finally {
      _genreRunning = false;
      if (unshown > 0 && !_disposed) _rebuild(lookUp: false);
    }
  }

  // ---- ratings found online (Part 7 step 4, 12 Dec 2026) ----
  // Like genres: a film or show with no audience score anywhere is looked up
  // (services/video_rating_lookup.dart), at most once a month when nothing was found, a second
  // apart. Kept by collection key and laid under the files, the server and the user's edits.

  /// Looks ratings up online; null (none: tests) unless main.dart sets one.
  VideoRatingLookup? ratingLookup;

  /// The secret store key for the user's OMDb key (Settings › Online lookups).
  static const omdbKeyName = 'omdb-api-key';

  Map<String, ({double? audience, int? critics, String? source, int at})> _foundRatings = {};
  final Map<String, DateTime> _ratingFailedAt = {};
  Timer? _ratingTimer;
  bool _ratingRunning = false;

  /// Where [c]'s rating was found online ("TVmaze"…), when it was.
  String? foundRatingSourceOf(VideoCollection c) {
    final f = _foundRatings[c.key];
    return f == null || (f.audience == null && f.critics == null) ? null : f.source;
  }

  bool get _ratingsOnline => ratingLookup != null && library.settings.online.onlineVideoRatings;

  /// Whether the user emptied [c]'s audience score on purpose (then it isn't looked up).
  bool _ratingEmptied(VideoCollection c) =>
      (_showInfoEdits[c.key]?.cleared.contains('audience') ?? false) ||
      c.main.any((v) => _edits[v.id]?.info?.cleared.contains('audience') ?? false);

  List<VideoCollection> _ratingCandidates() {
    final now = DateTime.now();
    return [
      for (final c in collections)
        if (collectionScore(c) == null &&
            !_ratingEmptied(c) &&
            (collectionType(c) != null || c.year != null || c.videos.any((v) => v.season != null)) &&
            (_foundRatings[c.key] == null ||
                (_foundRatings[c.key]!.audience == null &&
                    _foundRatings[c.key]!.critics == null &&
                    now.difference(DateTime.fromMillisecondsSinceEpoch(_foundRatings[c.key]!.at)) > genreRetryAfter)) &&
            (_ratingFailedAt[c.key] == null || now.difference(_ratingFailedAt[c.key]!) > genreFailedWait))
          c,
    ];
  }

  void _scheduleRatingLookup() {
    if (!_ratingsOnline || _ratingRunning || _ratingTimer != null) return;
    _ratingTimer = Timer(genreLookupDelay, () {
      _ratingTimer = null;
      unawaited(lookUpMissingRatings());
    });
  }

  /// Looks up every film and show with no rating, one at a time.
  Future<void> lookUpMissingRatings({Duration gap = const Duration(seconds: 1)}) async {
    if (!_ratingsOnline || _ratingRunning) return;
    _ratingRunning = true;
    var unshown = 0;
    try {
      for (final c in _ratingCandidates()) {
        if (!_ratingsOnline || _disposed) break;
        final RatingFind found;
        try {
          found = await ratingLookup!.find(c.name,
              type: collectionType(c), year: c.year, imdbId: infoOfCollection(c)?.imdbId);
        } catch (_) {
          _ratingFailedAt[c.key] = DateTime.now();
          continue;
        }
        if (_disposed) break;
        if (!found.found && found.incomplete) {
          _ratingFailedAt[c.key] = DateTime.now();
        } else {
          _foundRatings[c.key] =
              (audience: found.audience, critics: found.critics, source: found.source, at: DateTime.now().millisecondsSinceEpoch);
          if (found.found && ++unshown >= genresShownEvery) {
            unshown = 0;
            _rebuild(lookUp: false);
          }
          _saveSoon();
        }
        if (gap > Duration.zero) await Future<void>.delayed(gap);
      }
    } finally {
      _ratingRunning = false;
      if (unshown > 0 && !_disposed) _rebuild(lookUp: false);
    }
  }

  /// The user's OMDb key (Settings › Online lookups), or null.
  Future<String?> omdbKey() async => library.secrets?.read(omdbKeyName);

  /// Saves (or, empty, removes) the OMDb key, and looks again at films and shows nothing was
  /// found for (a key makes films findable).
  Future<void> setOmdbKey(String key) async {
    final k = key.trim();
    final store = library.secrets;
    if (store != null) {
      k.isEmpty ? await store.delete(omdbKeyName) : await store.write(omdbKeyName, k);
    }
    _foundRatings.removeWhere((_, f) => f.audience == null && f.critics == null);
    _ratingFailedAt.clear();
    _saveSoon();
    _scheduleRatingLookup();
  }

  /// How many genres found online are shown together (0.2.12).
  static const genresShownEvery = 20;

  /// Forgets the genres found online (Settings, or tests); they're looked up again.
  void forgetFoundGenres() {
    _foundGenres = {};
    _genreFailedAt.clear();
    _rebuild();
    _saveSoon();
  }

  /// Favourite collections, A–Z.
  List<VideoCollection> get favouriteCollections => [for (final c in collections) if (_favourites.contains(c.key)) c];

  Future<void> setFavourite(VideoCollection c, bool favourite) async {
    favourite ? _favourites.add(c.key) : _favourites.remove(c.key);
    notifyListeners();
    await _save();
  }

  /// The audio and subtitle choice to start [collection]'s videos with (null: the file's own).
  ({TrackPick? audio, TrackPick? subtitles}) trackChoiceFor(String collection) =>
      _trackChoices[_keyFrom(collection)] ?? (audio: null, subtitles: null);

  /// Remembers an audio or subtitle choice for the rest of [collection] (e.g. English audio for
  /// every episode of a dual-audio series).
  void rememberTrackChoice(String collection, {TrackPick? audio, TrackPick? subtitles}) {
    final key = _keyFrom(collection);
    final old = _trackChoices[key];
    _trackChoices[key] = (audio: audio ?? old?.audio, subtitles: subtitles ?? old?.subtitles);
    _saveSoon();
  }

  /// The next thing to watch in [c]: one in progress, else the first not watched after the last
  /// one watched, else the first not watched, else the first. Extras only if there's nothing else.
  VideoItem? nextUp(VideoCollection c) {
    // Not seasons marked special (0.1.66), unless there's nothing else.
    final regular = [for (final v in c.main) if (v.specialTitle == null) v];
    final list = regular.isNotEmpty ? regular : (c.main.isEmpty ? c.videos : c.main);
    if (list.isEmpty) return null;
    for (final v in list) {
      if (_places[v.id]?.inProgress ?? false) return v;
    }
    var lastWatched = -1;
    for (var i = 0; i < list.length; i++) {
      if (_places[list[i].id]?.watched ?? false) lastWatched = i;
    }
    for (var i = lastWatched + 1; i < list.length; i++) {
      if (!(_places[list[i].id]?.watched ?? false)) return list[i];
    }
    for (final v in list) {
      if (!(_places[v.id]?.watched ?? false)) return v;
    }
    return list.first;
  }

  /// The video after [v] in its collection (for playing on), or null at the end.
  VideoItem? after(VideoItem v) {
    final c = collectionOf(v);
    if (c == null) return null;
    final i = c.videos.indexWhere((x) => x.id == v.id);
    if (i < 0 || i + 1 >= c.videos.length) return null;
    final next = c.videos[i + 1];
    // Don't run on from the last episode into the extras, or into a season marked special
    // (0.1.66); within the specials it plays on.
    if (next.extra && !v.extra) return null;
    if (next.specialTitle != null && v.specialTitle == null) return null;
    return next;
  }

  /// The video before [v] in its collection (the previous-video button), or null at the start.
  /// From an extra it goes back through the extras, then to the last episode.
  VideoItem? before(VideoItem v) {
    final c = collectionOf(v);
    if (c == null) return null;
    final i = c.videos.indexWhere((x) => x.id == v.id);
    return i <= 0 ? null : c.videos[i - 1];
  }

  /// How many of [c]'s episodes (not extras) are watched.
  int watchedCount(VideoCollection c) => c.main.where((v) => _places[v.id]?.watched ?? false).length;

  /// The last time anything in [c] was watched (ms), or 0.
  int lastWatchedMs(VideoCollection c) =>
      c.videos.fold<int>(0, (m, v) => (_places[v.id]?.updatedMs ?? 0) > m ? _places[v.id]!.updatedMs : m);

  /// The collection's picture: the one the user chose, its poster, else its first video's
  /// thumbnail.
  String? coverFile(VideoCollection c) {
    final own = _ownPicture(_posters[c.key]);
    if (own != null) return own;
    final cover = c.cover;
    // A poster in the collection's folder, or one downloaded from its server (0.2.1).
    if (cover != null && (library.videoFolders.any((f) => isInsideAny(cover, [f])) || isInsideAny(cover, [storage.artDir]))) {
      return cover;
    }
    for (final v in c.main.isEmpty ? c.videos : c.main) {
      final t = thumbFile(v);
      if (t != null) return t;
    }
    return null;
  }

  /// The wide picture behind [c]'s page (23 Dec 2026): the one the user chose, else the one in its
  /// folder or from its server; null when there's neither (its page uses a video's picture).
  String? backdropFile(VideoCollection c) =>
      _ownPicture(_backdrops[c.key]) ?? _shared([for (final v in c.videos) ?v.backdrop]);

  /// A film's or a show's ratings and extra details (Part 7, 10 Dec 2026): a film's own (its main
  /// video's, the first part's for a film in parts), else what its videos' series says.
  VideoInfo? collectionInfo(VideoCollection c) => infoOfCollection(c);

  /// [c]'s ratings and extra details as its files and server say, without the user's changes
  /// (what Edit details' ↶ puts back, and what an edit is worked out against).
  VideoInfo? collectionInfoAsFound(VideoCollection c) => infoOfCollection(VideoCollection(
        name: c.name,
        category: c.category,
        videos: [for (final v in c.videos) _rawById[v.id] ?? v],
      ));

  /// Saves the ratings and extra details typed for [c] (Part 7 step 3): a film's on its video(s),
  /// a show's on the collection. [typed] is everything the boxes say.
  Future<void> setCollectionInfo(VideoCollection c, VideoInfo typed) async {
    final edit = InfoEdit.fromForm(collectionInfoAsFound(c), typed);
    if (opensAsFilm(c)) {
      await setEdits({
        for (final v in c.main) v.id: (_edits[v.id] ?? const VideoEdit()).merge(info: edit),
      });
      // merge() keeps the old edit's info when given an empty one: drop it here.
      if (edit.isEmpty) {
        for (final v in c.main) {
          final e = _edits[v.id];
          if (e == null) continue;
          final without = VideoEdit(
            title: e.title,
            collection: e.collection,
            category: e.category,
            season: e.season,
            episode: e.episode,
            subSeason: e.subSeason,
            year: e.year,
            genre: e.genre,
            description: e.description,
            cleared: e.cleared,
          );
          without.isEmpty ? _edits.remove(v.id) : _edits[v.id] = without;
        }
        _rebuild(lookUp: false);
        await _save();
      }
      return;
    }
    edit.isEmpty ? _showInfoEdits.remove(c.key) : _showInfoEdits[c.key] = edit;
    _rebuild(lookUp: false);
    await _save();
  }

  /// Whether [c]'s ratings or details were changed by the user (for writing tvshow.nfo).
  InfoEdit? showInfoEditOf(VideoCollection c) => _showInfoEdits[c.key];

  /// A season's poster (10 Dec 2026, media redesign Part 6): the one most of [list]'s videos
  /// share (from the season's folder, or downloaded from its server), else null.
  String? seasonCoverFile(List<VideoItem> list) => _shared([for (final v in list) ?v.seasonCover]);

  /// The picture most of a collection's videos share, from its folder or downloaded.
  String? _shared(List<String> pictures) {
    final counts = <String, int>{};
    for (final s in pictures) {
      counts[s] = (counts[s] ?? 0) + 1;
    }
    final ranked = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    for (final s in ranked) {
      if (library.videoFolders.any((f) => isInsideAny(s, [f])) || isInsideAny(s, [storage.artDir])) return s;
    }
    return null;
  }

  /// Edits a whole collection, like editing an album: a new name, year, genre or category is
  /// saved as an edit on every video in it; the description is the collection's own. Renaming
  /// keeps its favourite, description and track choices.
  Future<void> editCollection(
    VideoCollection c, {
    String? name,
    int? year,
    bool clearYear = false,
    String? genre,
    bool clearGenre = false,
    String? category,
    bool clearCategory = false,
    String? description,
  }) async {
    final newName = name?.trim();
    for (final v in c.videos) {
      final raw = _rawById[v.id] ?? v;
      final old = _edits[v.id] ?? const VideoEdit();
      var edit = old.merge(
        year: year,
        genre: genre,
        category: category,
        clear: {if (clearYear) 'year', if (clearGenre) 'genre', if (clearCategory) 'category'},
      );
      if (newName != null && newName.isNotEmpty) {
        edit = VideoEdit(
          title: edit.title,
          collection: newName == raw.collection ? null : newName,
          category: edit.category,
          season: edit.season,
          episode: edit.episode,
          subSeason: edit.subSeason,
          year: edit.year,
          genre: edit.genre,
          description: edit.description,
          cleared: edit.cleared,
          info: edit.info,
        );
      }
      if (edit.isEmpty) {
        _edits.remove(v.id);
      } else {
        _edits[v.id] = edit;
      }
    }
    final oldKey = c.key;
    // The same name (any case) keeps its key: a film that shares its name has its own (10 Dec 2026).
    final newKey = newName == null || newName.isEmpty || VideoCollection.keyFor(newName) == VideoCollection.keyFor(c.name)
        ? oldKey
        : VideoCollection.keyFor(newName);
    if (description != null) {
      description.trim().isEmpty ? _descriptions.remove(oldKey) : _descriptions[oldKey] = description.trim();
    }
    if (newKey != oldKey) {
      groups.renameKey(oldKey, newKey);
      if (_favourites.remove(oldKey)) _favourites.add(newKey);
      final d = _descriptions.remove(oldKey);
      if (d != null) _descriptions[newKey] = d;
      final si = _showInfoEdits.remove(oldKey);
      if (si != null) _showInfoEdits[newKey] = si;
      final t = _trackChoices.remove(oldKey);
      if (t != null) _trackChoices[newKey] = t;
      final poster = _posters.remove(oldKey);
      if (poster != null) _posters[newKey] = poster;
      final backdrop = _backdrops.remove(oldKey);
      if (backdrop != null) _backdrops[newKey] = backdrop;
      final shape = _collectionShapes.remove(oldKey);
      if (shape != null) _collectionShapes[newKey] = shape;
      final speed = _speeds.remove(oldKey);
      if (speed != null) _speeds[newKey] = speed;
      final titles = _seasonTitles.remove(oldKey);
      if (titles != null) _seasonTitles[newKey] = titles;
      final specials = _specialSeasons.remove(oldKey);
      if (specials != null) _specialSeasons[newKey] = specials;
      final shuffle = _shuffleChoices.remove(oldKey);
      if (shuffle != null) _shuffleChoices[newKey] = shuffle;
    }
    _rebuild();
    await _save();
  }

  /// A server video's downloaded copy here (downloads, 0.2.3; set by DownloadsModel): the file
  /// and its subtitle files, as an address to play. Null when it isn't downloaded.
  VideoAddress? Function(VideoItem v)? downloadedCopy;

  /// A server video's timeline preview sheets (10 Dec 2026; set by ServerVideosModel: from the PC
  /// service beside its Jellyfin server).
  PreviewSheets? Function(VideoItem v)? serverPreviewSheets;

  /// [v]'s timeline preview sheets made ahead of time on the PC: from the PC service for a server
  /// video, else from beside its file. Null when there are none (the live preview is used then).
  PreviewSheets? previewSheets(VideoItem v) {
    if (isServerVideo(v)) return serverPreviewSheets?.call(v);
    final file = playableFile(v);
    return file == null ? null : FolderPreviewSheets.beside(file);
  }

  /// A server video started playing (0.2.3: DownloadsModel downloads the next episodes ahead).
  void Function(VideoItem v)? onServerVideoStarted;

  /// The file to play, if it's still there and inside a video folder (a restored backup could
  /// name any path; 0.1.21 security review #3). A server video's file is its downloaded copy.
  String? playableFile(VideoItem v) => isServerVideo(v)
      ? downloadedCopy?.call(v)?.uri
      : (isUsableLocalFile(v.path, roots: library.videoFolders, extensions: videoFileExtensions) ? v.path : null);

  /// Where to play [v] from: its file, or (0.2.1) its server's address with the sign-in in
  /// headers. With [converted], a copy the server converts (for a device that can't play the
  /// original), starting at [start]. A downloaded copy plays first (0.2.3). Null when it can't be
  /// played now; [problemWith] says why.
  Future<VideoAddress?> playableAddress(VideoItem v, {bool converted = false, Duration? start, int? burnSubtitle}) async {
    if (isServerVideo(v)) {
      if (!converted && burnSubtitle == null) {
        final copy = downloadedCopy?.call(v);
        if (copy != null) return copy;
      }
      return remote?.streamFor(v, converted: converted, start: start, burnSubtitle: burnSubtitle);
    }
    final file = playableFile(v);
    return file == null ? null : VideoAddress(file);
  }

  // ---- intros, recaps and credits (19 Dec 2026, Part 9) ----

  /// Server videos' segments as last read (video_segments.json).
  final segmentCache = SegmentCache();
  bool _segmentCacheRead = false;

  /// [v]'s intros, recaps, credits and previews. A video from a folder: the
  /// `<name>.segments.json` the sorter saved beside it. A server video: asked of its server, kept
  /// for a week, and the last answer used when the server can't be reached (a downloaded copy).
  Future<List<VideoSegment>> segmentsFor(VideoItem v) async {
    if (!isServerVideo(v)) {
      if (!isUsableLocalFile(v.path, roots: library.videoFolders, extensions: videoFileExtensions)) return const [];
      try {
        final f = File('${p.withoutExtension(v.path)}.segments.json');
        return await f.exists() ? segmentsFromFile(await f.readAsString()) : const [];
      } catch (_) {
        return const [];
      }
    }
    if (!_segmentCacheRead) {
      _segmentCacheRead = true;
      segmentCache.readFrom(await storage.read(SegmentCache.fileName));
    }
    final kept = segmentCache.of(v.id);
    if (kept != null && kept.fresh) return kept.segments;
    final asked = await remote?.segmentsFor(v);
    if (asked == null) return kept?.segments ?? const [];
    segmentCache.put(v.id, asked);
    unawaited(storage.write(SegmentCache.fileName, segmentCache.toJson()));
    return asked;
  }

  /// Gives [to] the place [from] had (Make it mine: the copy in your folder carries on where
  /// the server one was; 0.2.3).
  void adoptPlace(String from, String to) {
    final place = _places[from];
    if (place == null || _places.containsKey(to)) return;
    _places[to] = place;
    notifyListeners();
    _saveSoon();
  }

  /// Why [v] can't be played now, in a sentence.
  String problemWith(VideoItem v) => isServerVideo(v)
      ? (remote?.problemFor(v) ?? 'The server this video is on can\'t be reached right now.')
      : 'This video isn\'t there any more. Rescan your video folders to tidy the list.';

  /// The video page started playing [id] at [at] (a server video tells its server).
  void playbackStarted(String id, Duration at, {bool converted = false}) {
    final v = _byId[id];
    if (v != null && isServerVideo(v)) {
      remote?.started(v, at, converted: converted);
      onServerVideoStarted?.call(v);
    }
  }

  /// The video page stopped playing [id] at [at] (a server video tells its server).
  void playbackStopped(String id, Duration at, Duration length) {
    final v = _byId[id];
    if (v != null && isServerVideo(v)) remote?.stopped(v, at, length);
  }

  // ---- .nfo files (services/video_nfo.dart) ----

  /// Whether the editors also save the details into .nfo files beside the videos (remembered;
  /// on unless the user turned it off). Not offered on Android, which can't write there.
  bool saveNfo = true;

  Future<void> setSaveNfo(bool on) async {
    if (saveNfo == on) return;
    saveNfo = on;
    notifyListeners();
    await _save();
  }

  /// Writes the details of [items] (as edited) into `<video>.nfo` beside each one, and a
  /// tvshow.nfo into the folder of each series they belong to. Only files inside the video
  /// folders are touched. Returns how many were written and what went wrong.
  Future<({int written, List<String> errors})> saveNfoFiles(Iterable<VideoItem> items) async {
    final roots = library.videoFolders;
    final jobs = <NfoJob>[];
    final touched = <String, VideoCollection>{};
    for (final item in items) {
      final v = _byId[item.id] ?? item;
      if (playableFile(v) == null) continue;
      final c = collectionOf(v);
      final series = c != null && c.videos.any((x) => x.season != null || x.episode != null);
      final emptied = _edits[v.id]?.cleared.contains('collection') ?? false;
      jobs.add(NfoJob(
        nfoPathFor(v.path),
        series ? 'episodedetails' : 'movie',
        {
          'title': v.title,
          // An emptied collection (10 Dec 2026) isn't written as "No collection".
          if (series) 'showtitle': emptied ? null : v.collection,
          if (series) 'season': v.season?.toString(),
          if (series) 'episode': v.episode?.toString(),
          // A film's `<set>` is the film collection it's in (9 Nov 2026), so Jellyfin, Kodi and
          // Plex group it the same way (and HomeTunes suggests it on a new install); none when
          // it isn't in one.
          if (!series) 'set': c == null ? null : groups.of(c.key).firstOrNull?.name,
          'year': v.year?.toString(),
          'genre': v.genre,
          'plot': v.description,
          // Ratings and details the user changed (Part 7 step 3); the rest of what's there stays.
          ...nfoInfoFields(_edits[v.id]?.info?.changed ?? const {}, v.info),
        },
      ));
      if (series && !emptied) touched[c.key] = c;
    }
    for (final c in touched.values) {
      final folder = _seriesFolder(c, roots);
      if (folder == null) continue;
      jobs.add(NfoJob(p.join(folder, showNfoName), 'tvshow', {
        'title': c.name,
        'year': c.year?.toString(),
        'genre': c.genre,
        'plot': c.description,
        ...nfoInfoFields(_showInfoEdits[c.key]?.changed ?? const {}, infoOfCollection(c)),
      }));
    }
    if (jobs.isEmpty) return (written: 0, errors: const <String>[]);
    final errors = await writeNfoFilesInBackground(jobs);
    return (written: jobs.length - errors.length, errors: errors);
  }

  /// The folder a series lives in (where its tvshow.nfo goes): the folder its name comes from,
  /// if every video in it is inside that folder, it isn't a category folder ("TV", "Films") and
  /// it isn't a video folder with other things loose in it. Null otherwise.
  String? _seriesFolder(VideoCollection c, List<String> roots) {
    String? folder;
    for (final v in c.videos) {
      final root = roots.where((r) => isInside(v.path, r)).firstOrNull;
      if (root == null) return null;
      final f = describeVideoPath(root, v.path).collectionFolder;
      if (folder != null && !p.equals(folder, f)) return null;
      folder = f;
      // Loose in a video folder: that folder holds other things too.
      if (roots.any((r) => p.equals(r, p.dirname(v.path)) && p.equals(r, f)) && v.season == null) return null;
    }
    if (folder == null || videoCategoryNames.contains(p.basename(folder).toLowerCase().trim())) return null;
    return folder;
  }

  /// The video's picture: the one the user chose, else its thumbnail (if it's inside the app's
  /// own art folder).
  String? thumbFile(VideoItem v) {
    final own = _ownPicture(_pictures[v.id]);
    if (own != null) return own;
    final t = v.thumb;
    return t != null && isInsideAny(t, [storage.artDir]) ? t : null;
  }

  // ---- picture shapes and speeds (Settings › Videos sets the usual ones) ----

  // A video's own picture shape (by id), a collection's own (by key), and each collection's
  // playing speed (by key).
  Map<String, PictureShape> _shapes = {};
  Map<String, PictureShape> _collectionShapes = {};
  Map<String, double> _speeds = {};

  /// The shape of [v]'s picture: its own, else the usual one.
  PictureShape shapeOf(VideoItem v) => _shapes[v.id] ?? library.settings.video.videoPictureShape;

  /// [v]'s own shape, or null when it uses the usual one.
  PictureShape? ownShapeOf(VideoItem v) => _shapes[v.id];

  PictureShape collectionShapeOf(VideoCollection c) => _collectionShapes[c.key] ?? library.settings.video.collectionPictureShape;
  PictureShape? ownCollectionShapeOf(VideoCollection c) => _collectionShapes[c.key];

  /// Gives videos [ids] their own picture shape, or with null the usual one.
  Future<void> setShapes(Iterable<String> ids, PictureShape? shape) async {
    for (final id in ids) {
      shape == null ? _shapes.remove(id) : _shapes[id] = shape;
    }
    notifyListeners();
    await _save();
  }

  Future<void> setCollectionShape(VideoCollection c, PictureShape? shape) async {
    shape == null ? _collectionShapes.remove(c.key) : _collectionShapes[c.key] = shape;
    notifyListeners();
    await _save();
  }

  // ---- season titles ("Season 1 - Offline News") ----

  // Titles the user gave seasons, by collection key then season ("1", or "1.2" for a sub
  // number; "" = no title, on purpose).
  Map<String, Map<String, String>> _seasonTitles = {};

  bool _inSeason(VideoItem v, int season, int? sub) => v.season == season && v.subSeason == sub;

  /// The title shown after "Season n" (or "Season n.[sub]"): the user's own, else what the
  /// season folder or the series' tvshow.nfo says (the most common among its videos). Null when
  /// there's none.
  String? seasonTitleOf(VideoCollection c, int season, [int? sub]) {
    final own = _seasonTitles[c.key]?[seasonText(season, sub)];
    if (own != null) return own.isEmpty ? null : own;
    return mostCommon([for (final v in c.videos) if (_inSeason(v, season, sub)) v.seasonTitle]);
  }

  /// The title the season's folder name gives ("Season 1 - Offline News" → "Offline News"),
  /// ignoring the user's own and any .nfo.
  String? folderSeasonTitle(VideoCollection c, int season, [int? sub]) {
    final roots = library.videoFolders;
    return mostCommon([
      for (final v in c.videos)
        if (_inSeason(v, season, sub))
          if (roots.where((r) => isInside(v.path, r)).firstOrNull case final root?)
            describeVideoPath(root, v.path).seasonTitle,
    ]);
  }

  /// Whether the user gave the season its own title (or cleared it).
  bool hasOwnSeasonTitle(VideoCollection c, int season, [int? sub]) =>
      _seasonTitles[c.key]?.containsKey(seasonText(season, sub)) ?? false;

  /// Gives a season its own title; '' shows none, null goes back to what the files say. With
  /// [writeNfo], the series' tvshow.nfo gets it too (`<namedseason>`; none removes it), so it
  /// survives a new install and other programs see it — whole seasons only, as .nfo files have
  /// no sub numbers. Returns what went wrong writing.
  Future<List<String>> setSeasonTitle(VideoCollection c, int season, String? title,
      {int? sub, bool writeNfo = false}) async {
    final t = title?.trim();
    final key = seasonText(season, sub);
    if (t == null) {
      _seasonTitles[c.key]?.remove(key);
      if (_seasonTitles[c.key]?.isEmpty ?? false) _seasonTitles.remove(c.key);
    } else {
      (_seasonTitles[c.key] ??= {})[key] = t;
    }
    notifyListeners();
    await _save();
    if (!writeNfo || sub != null) return const [];
    final folder = _seriesFolder(c, library.videoFolders);
    if (folder == null) return const [];
    return writeNfoFilesInBackground([
      NfoJob(p.join(folder, showNfoName), 'tvshow', {namedSeasonKey(season): t}),
    ]);
  }

  // ---- special seasons (0.1.66) ----

  // Seasons the user marked special, by collection key then season ("3", "1.2"), with the
  // title they chose ("OVA"). Kept in videos.json as specialSeasons.
  Map<String, Map<String, String>> _specialSeasons = {};

  /// The special title of a season, or null when it's a normal season.
  String? specialTitleOf(VideoCollection c, int season, [int? sub]) =>
      _specialSeasons[c.key]?[seasonText(season, sub)];

  /// Marks a season special with [title] (from Settings › Videos › Special season titles, or
  /// typed), or back to a normal season with null. Season 0 is already "Specials".
  Future<void> setSpecialSeason(VideoCollection c, int season, String? title, {int? sub}) async {
    final t = title?.trim();
    final key = seasonText(season, sub);
    if (t == null || t.isEmpty) {
      _specialSeasons[c.key]?.remove(key);
      if (_specialSeasons[c.key]?.isEmpty ?? false) _specialSeasons.remove(c.key);
    } else {
      (_specialSeasons[c.key] ??= {})[key] = t;
    }
    _rebuild();
    await _save();
  }

  /// Whether a group on a collection's page is a season the user marked special (for its badge).
  static bool isSpecialGroup(List<VideoItem> list) => list.firstOrNull?.specialTitle != null;

  /// Heading text for a group on a collection's page: "Season 1 – Offline News",
  /// "Season 1.2 – Outside".
  String groupLabel(VideoCollection c, String heading, List<VideoItem> list) {
    final first = list.firstOrNull;
    final season = first?.season;
    if (first == null || season == null || season == 0 || heading != 'Season ${first.seasonLabel}') return heading;
    final title = seasonTitleOf(c, season, first.subSeason);
    return title == null ? heading : '$heading – $title';
  }

  // ---- shuffle (0.2.6, state/video_shuffle.dart) ----

  // Seasons put in or taken out of a collection's shuffle, by collection key then heading
  // ("Season 2": false). Headings not here go by shuffledByDefault.
  Map<String, Map<String, bool>> _shuffleChoices = {};

  /// [c]'s headings as the shuffle sees them, in page order, each with whether it's in the whole
  /// collection's shuffle.
  List<ShuffleGroup> shuffleGroups(VideoCollection c) {
    final own = _shuffleChoices[c.key] ?? const {};
    return [
      for (final (h, list) in c.groups)
        ShuffleGroup(
          heading: h,
          label: h == null ? c.name : groupLabel(c, h, list),
          videos: list,
          included: h == null ? true : own[h] ?? shuffledByDefault(h, list),
        ),
    ];
  }

  /// Puts season [heading] in [c]'s shuffle, or takes it out.
  Future<void> setInShuffle(VideoCollection c, String heading, bool included) async {
    final list = [for (final (h, l) in c.groups) if (h == heading) l].firstOrNull ?? const <VideoItem>[];
    final own = _shuffleChoices[c.key] ??= {};
    // The usual choice for that heading isn't kept, so it follows the usual one later.
    included == shuffledByDefault(heading, list) ? own.remove(heading) : own[heading] = included;
    if (own.isEmpty) _shuffleChoices.remove(c.key);
    notifyListeners();
    await _save();
  }

  /// Puts every heading of [c] back to the usual choice.
  Future<void> resetShuffle(VideoCollection c) async {
    if (_shuffleChoices.remove(c.key) == null) return;
    notifyListeners();
    await _save();
  }

  /// A new shuffle of [c]: of season [heading] alone, else of the seasons in its shuffle. Null
  /// when there's nothing to shuffle (every season taken out).
  VideoShuffle? shuffleOf(VideoCollection c, {String? heading, Random? random}) {
    final groups = shuffleGroups(c);
    if (heading != null) {
      final g = groups.where((g) => g.heading == heading).firstOrNull;
      if (g == null || g.videos.isEmpty) return null;
      return VideoShuffle.of(c.name, g.videos, label: g.label, random: random);
    }
    final videos = [for (final g in groups) if (g.included) ...g.videos];
    if (videos.isEmpty) return null;
    return VideoShuffle.of(c.name, videos, label: shuffleLabel(groups), random: random);
  }

  /// The speed videos in [collection] play at: the last one chosen there, else the usual one.
  double speedFor(String collection) => _speeds[_keyFrom(collection)] ?? library.settings.video.defaultVideoSpeed;

  void rememberSpeed(String collection, double speed) {
    final key = _keyFrom(collection);
    if (_speeds[key] == speed) return;
    _speeds[key] = speed;
    _saveSoon();
  }

  // ---- pictures the user chose (Change picture… / Change poster…) ----

  // By video id, and by collection key: files in art/video/custom/.
  Map<String, String> _pictures = {};
  Map<String, String> _posters = {};
  Map<String, String> _backdrops = {};

  /// Where chosen pictures are kept (inside the thumbnail folder, whose tidy-up only looks at
  /// its own files, not sub-folders).
  String get customPictureDir => p.join(thumbDir, 'custom');

  String? _ownPicture(String? path) => path != null && isInsideAny(path, [storage.artDir]) ? path : null;

  bool hasOwnPicture(VideoItem v) => _pictures.containsKey(v.id);
  bool hasOwnPoster(VideoCollection c) => _posters.containsKey(c.key);
  bool hasOwnBackdrop(VideoCollection c) => _backdrops.containsKey(c.key);

  /// Whether the user wrote [c]'s description (Edit collection), rather than its tvshow.nfo.
  bool hasOwnDescription(VideoCollection c) => _descriptions.containsKey(c.key);

  /// Gives [v] the picture [bytes] (a JPEG or PNG, already made a sensible size), or with null
  /// goes back to the automatic one.
  Future<void> setPicture(VideoItem v, List<int>? bytes) async {
    if (bytes == null) {
      _pictures.remove(v.id);
    } else {
      _pictures[v.id] = await _keep(bytes);
    }
    await _afterPictureChange();
  }

  /// Gives collection [c] the poster [bytes], or with null goes back to the automatic one.
  Future<void> setPoster(VideoCollection c, List<int>? bytes) async {
    if (bytes == null) {
      _posters.remove(c.key);
    } else {
      _posters[c.key] = await _keep(bytes);
    }
    await _afterPictureChange();
  }

  /// Gives collection [c]'s page the background [bytes], or with null goes back to the automatic one.
  Future<void> setBackdrop(VideoCollection c, List<int>? bytes) async {
    if (bytes == null) {
      _backdrops.remove(c.key);
    } else {
      _backdrops[c.key] = await _keep(bytes);
    }
    await _afterPictureChange();
  }

  /// Saves a chosen picture under a name made from its contents (so the same one is kept once,
  /// and a changed picture never shows an old cached copy).
  Future<String> _keep(List<int> bytes) {
    final png = bytes.length > 4 && bytes[0] == 0x89 && bytes[1] == 0x50;
    return _pictureStore.store(bytes, png ? '.png' : '.jpg');
  }

  late final CustomArtStore _pictureStore = CustomArtStore(customPictureDir);

  Future<void> _afterPictureChange() async {
    notifyListeners();
    await _save();
    // Pictures no longer used by anything go (film collections' own pictures too).
    await _pictureStore.removeUnused({
      ..._pictures.values,
      ..._posters.values,
      ..._backdrops.values,
      for (final g in groups.all) ?groupPosterFile(g),
    });
  }

  // ---- a film collection's own picture (9 Nov 2026, step 3) ----

  /// The picture chosen for film collection [g], or null (its films' posters are tiled).
  String? groupPosterFile(VideoGroup g) {
    final name = g.poster;
    if (name == null) return null;
    final f = p.join(customPictureDir, p.basename(name));
    return File(f).existsSync() ? f : null;
  }

  /// Gives film collection [g] the picture [bytes], or with null goes back to its films' posters.
  /// Kept with the collection, so it's the same for every profile.
  Future<void> setGroupPoster(VideoGroup g, List<int>? bytes) async {
    g.poster = bytes == null ? null : p.basename(await _keep(bytes));
    await _afterPictureChange();
  }

  // ---- loading and saving ----

  Future<void> load() => _load(switching: false);

  /// Someone else is watching (Profiles, phase 1): what's waiting is saved for the one leaving,
  /// then their edits and places are read from [mine]. The videos found stay as they are.
  Future<void> usePersonal(Storage mine) async {
    await flushPendingSaves();
    personal = mine;
    await _load(switching: true);
  }

  Future<void> _load({required bool switching}) async {
    final shared = await storage.read(fileName);
    final mine = await personal.read(editsFileName), places_ = await personal.read(placesFileName);
    if (!switching && shared is! Map && mine is! Map && places_ is! Map) return;
    // Before 0.2.13 everything was in videos.json; a restored backup still has it there. Then
    // videos.json is the newest and whole account of the person's part (a restore writes only
    // that file), so the person's own files are set aside, and it moves to them at the end.
    final moving = shared is Map && shared.keys.any((k) => editKeys.contains(k) || placeKeys.contains(k));
    final Map j = {
      if (!moving && mine is Map) ...mine,
      if (!moving && places_ is Map) ...places_,
      if (shared is Map) ...shared,
    };
    var damaged = false;
    final scanned = <VideoItem>[];
    for (final v in (j['videos'] is List ? j['videos'] as List : const [])) {
      try {
        scanned.add(VideoItem.fromJson(Map<String, dynamic>.from(v as Map)));
      } catch (_) {
        damaged = true;
      }
    }
    final edits = <String, VideoEdit>{};
    final e = j['edits'];
    if (e is Map) {
      for (final entry in e.entries) {
        try {
          edits[entry.key as String] = VideoEdit.fromJson(Map<String, dynamic>.from(entry.value as Map));
        } catch (_) {
          damaged = true;
        }
      }
    }
    final places = <String, VideoPlace>{};
    final pl = j['places'];
    if (pl is Map) {
      for (final entry in pl.entries) {
        try {
          places[entry.key as String] = VideoPlace.fromJson(Map<String, dynamic>.from(entry.value as Map));
        } catch (_) {
          damaged = true;
        }
      }
    }
    // Collections: favourites, descriptions, audio / subtitle choices.
    final favourites = <String>{};
    final descriptions = <String, String>{};
    final choices = <String, ({TrackPick? audio, TrackPick? subtitles})>{};
    try {
      favourites.addAll((j['favourites'] as List? ?? const []).cast<String>());
      final d = j['descriptions'];
      if (d is Map) descriptions.addAll(d.cast<String, String>());
      final t = j['trackChoices'];
      if (t is Map) {
        for (final e in t.entries) {
          final m = e.value as Map;
          TrackPick? pick(String k) => m[k] is Map ? TrackPick.fromJson(Map<String, dynamic>.from(m[k] as Map)) : null;
          choices[e.key as String] = (audio: pick('audio'), subtitles: pick('subtitles'));
        }
      }
    } catch (_) {
      damaged = true;
    }
    // Genres found online: {"silo": {"genre": "Drama, Sci-Fi", "source": "TVmaze", "at": 1730…}},
    // or no "genre" when nothing was found.
    final fg = j['foundGenres'];
    final foundGenres = <String, ({String? genre, String? source, int at})>{
      if (fg is Map)
        for (final e in fg.entries)
          if (e.key is String && e.value is Map && (e.value as Map)['at'] is int)
            e.key as String: (
              genre: genreLine(genresIn((e.value as Map)['genre'] is String ? (e.value as Map)['genre'] as String : null)),
              source: (e.value as Map)['source'] is String ? (e.value as Map)['source'] as String : null,
              at: (e.value as Map)['at'] as int,
            ),
    };
    if (damaged) await storage.keepCopy(fileName);
    // Film collections (8 Nov 2026): the user's groups of films, shared by every profile.
    groups.load(j['groups'], j['groupsRemoved']);
    _dismissedSuggestions = {
      if (j['groupsDismissed'] is List)
        for (final d in j['groupsDismissed'] as List) if (d is String) d,
    };
    _foundGenres = foundGenres;
    _foundRatings = {
      if (j['foundRatings'] is Map)
        for (final e in (j['foundRatings'] as Map).entries)
          if (e.key is String && e.value is Map && (e.value as Map)['at'] is int)
            e.key as String: (
              audience: VideoInfo.score((e.value as Map)['audience']),
              critics: VideoInfo.percent((e.value as Map)['critics']),
              source: (e.value as Map)['source'] is String ? (e.value as Map)['source'] as String : null,
              at: (e.value as Map)['at'] as int,
            ),
    };
    _scanned = scanned;
    _edits = edits;
    _places = places;
    _favourites = favourites;
    _descriptions = descriptions;
    _showInfoEdits = {
      if (j['showInfoEdits'] is Map)
        for (final e in (j['showInfoEdits'] as Map).entries)
          if (e.key is String) e.key as String: ?InfoEdit.fromJson(e.value),
    };
    _trackChoices = choices;
    saveNfo = j['saveNfo'] != false;
    shareGroups = j['shareGroups'] != false;
    Map<String, String> strings(Object? m) =>
        m is Map ? {for (final e in m.entries) if (e.key is String && e.value is String) e.key as String: e.value as String} : {};
    _pictures = strings(j['pictures']);
    _posters = strings(j['posters']);
    _backdrops = strings(j['backdrops']);
    Map<String, PictureShape> shapes(Object? m) => {
          for (final e in strings(m).entries)
            if (PictureShape.byName(e.value) != null) e.key: PictureShape.byName(e.value)!
        };
    _shapes = shapes(j['shapes']);
    _collectionShapes = shapes(j['collectionShapes']);
    final sp = j['speeds'];
    _speeds = sp is Map
        ? {
            for (final e in sp.entries)
              if (e.key is String && e.value is num && (e.value as num) > 0 && (e.value as num) <= 4)
                e.key as String: (e.value as num).toDouble()
          }
        : {};
    // Season titles: {"silo": {"1": "Offline News", "1.2": "Outside"}}.
    final st = j['seasonTitles'];
    final seasonKey = RegExp(r'^\d{1,3}(\.\d{1,3})?$');
    _seasonTitles = {
      if (st is Map)
        for (final e in st.entries)
          if (e.key is String && e.value is Map)
            e.key as String: {
              for (final s in (e.value as Map).entries)
                if (s.key is String && seasonKey.hasMatch(s.key as String) && s.value is String)
                  s.key as String: s.value as String,
            },
    }..removeWhere((_, v) => v.isEmpty);
    // Special seasons (0.1.66): {"silo": {"3": "OVA"}}.
    final sp2 = j['specialSeasons'];
    _specialSeasons = {
      if (sp2 is Map)
        for (final e in sp2.entries)
          if (e.key is String && e.value is Map)
            e.key as String: {
              for (final s in (e.value as Map).entries)
                if (s.key is String &&
                    seasonKey.hasMatch(s.key as String) &&
                    s.value is String &&
                    (s.value as String).trim().isNotEmpty)
                  s.key as String: (s.value as String).trim(),
            },
    }..removeWhere((_, v) => v.isEmpty);
    // Shuffle (0.2.6): {"silo": {"Season 2": false, "Specials": true}}.
    final sh = j['shuffle'];
    _shuffleChoices = {
      if (sh is Map)
        for (final e in sh.entries)
          if (e.key is String && e.value is Map)
            e.key as String: {
              for (final s in (e.value as Map).entries)
                if (s.key is String && s.value is bool) s.key as String: s.value as bool,
            },
    }..removeWhere((_, v) => v.isEmpty);
    _rebuild();
    if (moving) await _save();
  }

  Timer? _saveTimer;

  Future<bool> _save() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final all = <String, dynamic>{
      'videos': [for (final v in _scanned) v.toJson()],
      'edits': {for (final e in _edits.entries) e.key: e.value.toJson()},
      'places': {for (final e in _places.entries) e.key: e.value.toJson()},
      if (!saveNfo) 'saveNfo': false,
      if (!shareGroups) 'shareGroups': false,
      if (_pictures.isNotEmpty) 'pictures': _pictures,
      if (_posters.isNotEmpty) 'posters': _posters,
      if (_backdrops.isNotEmpty) 'backdrops': _backdrops,
      if (_shapes.isNotEmpty) 'shapes': {for (final e in _shapes.entries) e.key: e.value.name},
      if (_collectionShapes.isNotEmpty) 'collectionShapes': {for (final e in _collectionShapes.entries) e.key: e.value.name},
      if (_speeds.isNotEmpty) 'speeds': _speeds,
      if (_seasonTitles.isNotEmpty)
        'seasonTitles': {
          for (final e in _seasonTitles.entries) e.key: {for (final s in e.value.entries) s.key: s.value},
        },
      if (_specialSeasons.isNotEmpty)
        'specialSeasons': {
          for (final e in _specialSeasons.entries) e.key: {for (final s in e.value.entries) s.key: s.value},
        },
      if (_shuffleChoices.isNotEmpty)
        'shuffle': {
          for (final e in _shuffleChoices.entries) e.key: {for (final s in e.value.entries) s.key: s.value},
        },
      if (!groups.isEmpty) 'groups': groups.toJson(),
      if (groups.removed.isNotEmpty) 'groupsRemoved': groups.removed,
      if (_dismissedSuggestions.isNotEmpty) 'groupsDismissed': _dismissedSuggestions.toList()..sort(),
      if (_favourites.isNotEmpty) 'favourites': _favourites.toList()..sort(),
      if (_descriptions.isNotEmpty) 'descriptions': _descriptions,
      if (_showInfoEdits.isNotEmpty) 'showInfoEdits': {for (final e in _showInfoEdits.entries) e.key: e.value.toJson()},
      if (_foundRatings.isNotEmpty)
        'foundRatings': {
          for (final e in _foundRatings.entries)
            e.key: {
              'audience': ?e.value.audience,
              'critics': ?e.value.critics,
              'source': ?e.value.source,
              'at': e.value.at,
            }
        },
      if (_foundGenres.isNotEmpty)
        'foundGenres': {
          for (final e in _foundGenres.entries)
            e.key: {
              if (e.value.genre != null) 'genre': e.value.genre,
              if (e.value.source != null) 'source': e.value.source,
              'at': e.value.at,
            }
        },
      if (_trackChoices.isNotEmpty)
        'trackChoices': {
          for (final e in _trackChoices.entries)
            e.key: {
              if (e.value.audio != null) 'audio': e.value.audio!.toJson(),
              if (e.value.subtitles != null) 'subtitles': e.value.subtitles!.toJson(),
            }
        },
    };
    // Three files since 0.2.13 (Profiles plan, phase 0): the person's edits and places first, then
    // the shared part, so a save cut short never leaves the personal part only in the old place.
    Map<String, dynamic> only(Set<String> keys) => {for (final k in keys) if (all.containsKey(k)) k: all[k]};
    final edits = await personal.write(editsFileName, only(editKeys));
    final places = await personal.write(placesFileName, only(placeKeys));
    final shared = await storage.write(fileName, {
      for (final e in all.entries)
        if (!editKeys.contains(e.key) && !placeKeys.contains(e.key)) e.key: e.value,
    });
    return edits && places && shared;
  }

  /// Saves a couple of seconds from now (places change often while a video plays).
  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _save);
  }

  /// A save within [quietSaveEvery], unless one is already coming (0.2.8: a playing video's place,
  /// so the file isn't written every few seconds).
  void _saveLater() {
    _saveTimer ??= Timer(quietSaveEvery, _save);
  }

  /// Saves anything waiting now (the app is going into the background or closing).
  Future<void> flushPendingSaves() async {
    if (_saveTimer != null) await _save();
  }

  // ---- one folder's options (Settings › Folders & scanning › Folder options) ----

  /// The video folder whose options apply to [path]: the innermost one holding it (the most
  /// folders deep, counted the same way as LibraryModel.ownerFolder; refactor phase 1: it
  /// compared the paths' text length before).
  String? ownerFolder(String path) => owningFolder(path, library.videoFolders);

  /// Left out by its folder's File types (switched off types are kept in LibraryModel's
  /// hiddenFormats, the same setting the music and audiobook folders use).
  bool _formatHidden(VideoItem v) {
    final owner = ownerFolder(v.path);
    return owner != null && !library.formatShown(owner, LibraryModel.formatOf(v.path));
  }

  /// The file types found in [folder] at the last scan (switched off ones included), with how
  /// many videos of each, A–Z.
  Map<String, int> formatsIn(String folder) =>
      formatCounts([for (final v in _scanned) v.path], folder, library.videoFolders);

  /// The switched-off types of the video folders, to notice a change.
  String _hiddenKey() => [for (final f in library.videoFolders) '$f=${library.hiddenFormats[f]?.join(',')}'].join('|');
  String _knownHidden = '';

  /// Rescans just [folder] (its options window). Videos elsewhere are left as they are.
  Future<void> scanFolder(String folder) {
    final next = _jobs.then((_) => _scanOne(folder));
    _jobs = next.catchError((_) {});
    return next;
  }

  Future<void> _scanOne(String folder) async {
    if (await checkAccess() != MusicAccess.allowed) {
      error = 'HomeTunes needs "Photos and videos" access to list your videos.';
      notifyListeners();
      return;
    }
    if (!await folderReachable(folder)) {
      error = 'Can\'t reach $folder right now, so the videos found there before are kept.';
      notifyListeners();
      return;
    }
    busy = true;
    error = null;
    status = 'Looking for videos in ${p.basename(folder)}…';
    notifyListeners();
    try {
      final previous = {for (final v in _scanned) v.id: v};
      final found = await _scanner.scan([folder], previous: previous);
      final foundIds = {for (final v in found) v.id};
      // Everything outside the folder stays; everything inside comes from this scan.
      _scanned = [
        for (final v in _scanned)
          if (!foundIds.contains(v.id) && (!isInside(v.path, folder) || _unread(v))) v,
        ...found,
      ];
      offlineFolders = [for (final f in offlineFolders) if (f != folder) f];
      await _followMoved(previous);
      if (_scanner.unreadable.isNotEmpty) error = _unreadMessage();
      await _save();
    } catch (e) {
      error = 'Video scan failed: $e';
    } finally {
      busy = false;
      status = null;
      _rebuild();
    }
    unawaited(makeThumbnails());
  }

  /// Gives videos with no genre their collection's (4 Nov 2026): the genres the other videos in
  /// it have (a series' episodes from one with an .nfo), else the ones found online. A video
  /// whose genre the user emptied on purpose stays without.
  List<VideoItem> _fillGenres(List<VideoItem> list) {
    final byKey = <String, List<VideoItem>>{};
    for (final v in list) {
      (byKey[keyOf(v)] ??= []).add(v);
    }
    final lines = <String, String?>{
      for (final e in byKey.entries)
        e.key: genreLine(VideoCollection(name: e.key, videos: e.value).genres) ?? _foundGenres[e.key]?.genre,
    };
    return [
      for (final v in list)
        if (v.genres.isEmpty && !(_edits[v.id]?.cleared.contains('genre') ?? false))
          switch (lines[keyOf(v)]) {
            final String line => v.withGenre(line),
            _ => v,
          }
        else
          v,
    ];
  }

  // ---- films that share a name (10 Dec 2026; claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 1) ----

  /// Works out each video's collection key ([keyOf]): its name's, unless two or more different
  /// films have that name, when each film gets its own (`splitFilms`). Then moves what was kept
  /// under the name's key to the films' keys (or back, when a film has its name to itself again).
  void _assignKeys(List<VideoItem> list) {
    final byName = <String, List<VideoItem>>{};
    for (final v in list) {
      (byName[VideoCollection.keyFor(v.collection)] ??= []).add(v);
    }
    final keys = <String, String>{};
    final splits = <String, List<String>>{};
    final alone = <String, VideoItem>{}; // name key → its one film
    for (final e in byName.entries) {
      final split = splitFilms(e.key, e.value);
      if (split == null) {
        for (final v in e.value) {
          keys[v.id] = e.key;
        }
        final main = [for (final v in e.value) if (!v.extra) v];
        if (main.length == 1 && main.single.season == null && main.single.episode == null) alone[e.key] = main.single;
        continue;
      }
      splits[e.key] = split.keys.toList();
      for (final f in split.entries) {
        for (final v in f.value) {
          keys[v.id] = f.key;
        }
      }
    }
    _keyOfVideo = keys;
    _moveSplitKeys(splits, alone);
  }

  /// Everything kept by collection key in this model (videos.json), to move it with the films.
  List<_KeyStore> get _keyStores => [
        _KeyStore.set(_favourites),
        _KeyStore.map(_descriptions),
        _KeyStore.map(_showInfoEdits),
        _KeyStore.map(_trackChoices),
        _KeyStore.map(_posters),
        _KeyStore.map(_backdrops),
        _KeyStore.map(_collectionShapes),
        _KeyStore.map(_speeds),
        _KeyStore.map(_seasonTitles),
        _KeyStore.map(_specialSeasons),
        _KeyStore.map(_shuffleChoices),
        _KeyStore.map(_foundGenres),
        _KeyStore.map(_foundRatings),
      ];

  bool _keptUnder(String key, List<_KeyStore> stores) => groups.contains(key) || stores.any((s) => s.has(key));

  void _moveSplitKeys(Map<String, List<String>> splits, Map<String, VideoItem> alone) {
    final stores = _keyStores;
    var moved = false;
    // A name now shared by different films: what was kept under the name is each film's (a
    // favourite, a picture, a place in a film collection), once, before either has its own.
    for (final e in splits.entries) {
      final base = e.key, films = e.value;
      if (films.any((k) => _keptUnder(k, stores))) continue;
      if (_keptUnder(base, stores)) {
        for (final s in stores) {
          if (!s.has(base)) continue;
          for (final k in films) {
            s.copy(base, k);
          }
          s.remove(base);
        }
        if (groups.splitKey(base, films)) onGroupsChanged?.call();
        moved = true;
      }
      onCollectionKeysMoved?.call(base, films);
    }
    // A film that had to share its name and now has it to itself (the other one went): what was
    // kept under its own key goes back under the name.
    if (alone.isNotEmpty) {
      final own = <String>{
        for (final s in stores) ...s.keys().where(_filmStamp.hasMatch),
        for (final g in groups.all) ...g.keys.where(_filmStamp.hasMatch),
      };
      for (final k in own) {
        final base = k.substring(0, _filmStamp.firstMatch(k)!.start);
        final film = alone[base];
        if (film == null || !k.startsWith(filmKey(base, filmFolderOf(film)))) continue;
        if (_keptUnder(base, stores)) continue;
        for (final s in stores) {
          if (!s.has(k)) continue;
          s.copy(k, base);
          s.remove(k);
        }
        groups.renameKey(k, base);
        onCollectionKeysMoved?.call(k, [base]);
        moved = true;
      }
    }
    if (moved) _saveSoon();
  }

  void _rebuild({bool lookUp = true}) {
    _lengthsWaiting = false; // anything waiting is in this one
    final everything = [..._scanned, ..._remote];
    _rawById = {for (final v in everything) v.id: v};
    final edited = [for (final v in everything) if (!_formatHidden(v)) _edits[v.id]?.applyTo(v) ?? v];
    _assignKeys(edited);
    final all = _fillGenres(edited)
      ..sort((a, b) {
        final t = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        return t != 0 ? t : a.path.compareTo(b.path);
      });
    videos = all;
    _byId = {for (final v in all) v.id: v};
    // Collections, like albums: the videos grouped by collection name (any case), a film that
    // shares its name with another film on its own (10 Dec 2026).
    final groups = <String, List<VideoItem>>{};
    for (final v in all) {
      (groups[keyOf(v)] ??= []).add(v);
    }
    // Seasons marked special (0.1.66): their videos carry the title, which decides their
    // heading and place (after the normal seasons) and keeps Up next off them.
    if (_specialSeasons.isNotEmpty) {
      for (final e in groups.entries) {
        final marks = _specialSeasons[e.key];
        if (marks == null) continue;
        e.value.setAll(0, [
          for (final v in e.value)
            v.season == null || v.season == 0 || v.extra ? v : v.withSpecial(marks[seasonText(v.season!, v.subSeason)]),
        ]);
      }
      final marked = {for (final l in groups.values) for (final v in l) v.id: v};
      videos = [for (final v in all) marked[v.id] ?? v];
      _byId = {for (final v in videos) v.id: v};
    }
    // Ratings found online (Part 7 step 4), under everything else: they fill a collection's
    // series details only where nothing gave a score.
    if (_foundRatings.isNotEmpty) {
      final changed = <String, VideoItem>{};
      for (final e in groups.entries) {
        final f = _foundRatings[e.key];
        if (f == null || (f.audience == null && f.critics == null)) continue;
        final found = VideoInfo(audience: f.audience, critics: f.critics);
        e.value.setAll(0, [for (final v in e.value) v.withShowInfo((v.showInfo ?? VideoInfo.none).or(found))]);
        for (final v in e.value) {
          changed[v.id] = v;
        }
      }
      if (changed.isNotEmpty) {
        videos = [for (final v in videos) changed[v.id] ?? v];
        _byId = {for (final v in videos) v.id: v};
      }
    }
    // A show's ratings and details as the user changed them (Part 7 step 3).
    if (_showInfoEdits.isNotEmpty) {
      final changed = <String, VideoItem>{};
      for (final e in groups.entries) {
        final edit = _showInfoEdits[e.key];
        if (edit == null) continue;
        e.value.setAll(0, [for (final v in e.value) v.withShowInfo(edit.apply(v.showInfo))]);
        for (final v in e.value) {
          changed[v.id] = v;
        }
      }
      if (changed.isNotEmpty) {
        videos = [for (final v in videos) changed[v.id] ?? v];
        _byId = {for (final v in videos) v.id: v};
      }
    }
    final built = <VideoCollection>[];
    for (final e in groups.entries) {
      final list = sortForCollection(e.value);
      final years = [for (final v in list) if (v.year != null) v.year!];
      final name = mostCommon(list.map((v) => v.collection))!;
      built.add(VideoCollection(
        name: name,
        key: e.key == VideoCollection.keyFor(name) ? null : e.key,
        videos: list,
        category: mostCommon(list.map((v) => v.category)),
        year: years.isEmpty ? null : years.reduce((a, b) => a < b ? a : b),
        genre: mostCommon(list.map((v) => v.genre)),
        // The user's own description, else the series' tvshow.nfo one.
        description: _descriptions[e.key] ?? mostCommon(list.map((v) => v.showPlot)),
        cover: mostCommon(list.map((v) => v.cover)),
      ));
    }
    built.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    collections = built;
    _collectionByKey = {for (final c in built) c.key: c};
    notifyListeners();
    if (lookUp) {
      _scheduleGenreLookup();
      _scheduleRatingLookup();
    }
  }

  // ---- folders and scanning ----

  void _onLibraryChanged() {
    // The usual picture shapes changed (Settings › Videos): the Videos tab redraws.
    final shapes = (library.settings.video.videoPictureShape, library.settings.video.collectionPictureShape);
    if (shapes != _knownShapes) {
      _knownShapes = shapes;
      notifyListeners();
    }
    // A video folder's File types changed: shown or left out at once, no scan needed.
    final hidden = _hiddenKey();
    if (hidden != _knownHidden) {
      _knownHidden = hidden;
      _rebuild();
    }
    final now = library.videoFolders;
    if (listEquals(now, _knownFolders)) return;
    final added = now.any((f) => !_knownFolders.contains(f));
    _knownFolders = List.of(now);
    // Removed only: drop that folder's videos at once, no scan needed.
    _scanned = [for (final v in _scanned) if (now.any((f) => isInside(v.path, f))) v];
    offlineFolders = [for (final f in offlineFolders) if (now.contains(f)) f];
    _rebuild();
    _pendingSave = _save();
    if (added) scan();
  }

  Future<void> _pendingSave = Future.value();
  late (PictureShape, PictureShape) _knownShapes = (library.settings.video.videoPictureShape, library.settings.video.collectionPictureShape);

  /// Waits for any scan and save in progress (tests, and before a restore).
  Future<void> settle() async {
    await _jobs;
    await _pendingSave;
    await flushPendingSaves();
  }

  Future<void> _jobs = Future.value();

  /// Looks for new, changed and removed videos in every video folder. Scans queue up.
  Future<void> scan() {
    final next = _jobs.then((_) => _scan());
    _jobs = next.catchError((_) {});
    return next;
  }

  Future<void> _scan() async {
    final folders = List.of(library.videoFolders);
    if (folders.isEmpty) {
      error = null;
      notifyListeners();
      return;
    }
    if (await checkAccess() != MusicAccess.allowed) {
      error = 'HomeTunes needs "Photos and videos" access to list your videos.';
      notifyListeners();
      return;
    }
    busy = true;
    error = null;
    status = 'Looking for videos…';
    notifyListeners();
    try {
      final (:reachable, :offline) = await checkFolders(folders, folderReachable);
      offlineFolders = offline;
      final previous = {for (final v in _scanned) v.id: v};
      final found = await _scanner.scan(reachable, previous: previous);
      final foundIds = {for (final v in found) v.id};
      final kept = [
        for (final v in _scanned)
          if (!foundIds.contains(v.id) && (offlineFolders.any((f) => isInside(v.path, f)) || _unread(v))) v
      ];
      _scanned = [...found, ...kept];
      await _followMoved(previous);
      if (_scanner.unreadable.isNotEmpty) error = _unreadMessage();
      if (offlineFolders.isNotEmpty) {
        error = 'Can\'t reach ${offlineFolders.join(', ')} right now, so its videos are shown as they were.';
      }
      await _save();
    } catch (e) {
      error = 'Video scan failed: $e';
    } finally {
      busy = false;
      status = null;
      _rebuild();
    }
    unawaited(makeThumbnails());
  }

  // ---- videos that moved, or couldn't be seen (0.2.30) ----

  /// What the profiles not in use refer to, and moving their things to videos' new ids
  /// (ProfilesModel, set in main). Null with no profiles.
  Future<Set<String>> Function()? idsUsedByOthers;
  Future<void> Function(Map<String, String> moved)? followForOthers;

  /// In a folder the last scan couldn't read: still there, as far as anyone knows.
  bool _unread(VideoItem v) => _scanner.unreadable.any((f) => isInside(v.path, f));

  String _unreadMessage() => 'Can\'t read ${_scanner.unreadable.join(', ')} right now, so its videos are shown as they were.';

  /// After a scan: places, edits and pictures follow videos that moved or were renamed. Those of
  /// videos that aren't there any more are kept, for if they come back. (Before 0.2.30 they were
  /// deleted at the first scan that didn't find the video.)
  Future<void> _followMoved(Map<String, VideoItem> previous) async {
    final ids = {for (final v in _scanned) v.id};
    final added = [for (final v in _scanned) if (!previous.containsKey(v.id)) v];
    if (added.isEmpty) return;
    final gone = <String, VideoItem?>{
      for (final id in {..._places.keys, ..._edits.keys, ..._pictures.keys, ..._shapes.keys, ...?await idsUsedByOthers?.call()})
        if (id.startsWith('video:') && !ids.contains(id)) id: previous[id],
    };
    if (gone.isEmpty) return;
    final moved = matchMovedVideos(gone, added);
    if (moved.isEmpty) return;
    void move<T>(Map<String, T> m) {
      for (final e in moved.entries) {
        final had = m.remove(e.key);
        if (had != null) m.putIfAbsent(e.value, () => had);
      }
    }

    move(_places);
    move(_edits);
    move(_pictures);
    move(_shapes);
    await followForOthers?.call(moved);
  }

  // ---- thumbnails ----

  bool _thumbing = false;
  final Set<String> _thumbFailed = {};

  /// Videos whose languages couldn't be read this time (19 Dec 2026, Part 9): not tried again
  /// until HomeTunes starts again.
  final Set<String> _langsFailed = {};

  /// Where thumbnails are kept.
  String get thumbDir => p.join(storage.artDir, 'video');

  /// Makes a picture for every video without one, one at a time, and learns their lengths. Then
  /// (19 Dec 2026, Part 9) looks inside every video whose sound and subtitle languages aren't known
  /// yet, in the same hidden player (a new video learns them while its picture is made).
  Future<void> makeThumbnails() async {
    final maker = thumbnailer;
    if (maker == null || _thumbing) return;
    _thumbing = true;
    var done = 0;
    try {
      while (true) {
        VideoItem? next;
        for (final v in _scanned) {
          final t = v.thumb;
          if (!_thumbFailed.contains(v.id) && (t == null || !File(t).existsSync())) {
            next = v;
            break;
          }
        }
        if (next == null) {
          // Pictures done: languages for videos that had a picture before languages were kept.
          VideoItem? look;
          for (final v in _scanned) {
            if (v.languages == null && !_langsFailed.contains(v.id)) {
              look = v;
              break;
            }
          }
          if (look == null) break;
          final langs = await maker.languages(look.path);
          if (langs == null) {
            _langsFailed.add(look.id);
          } else {
            _update(look.id, (v) => v.withLanguages(langs));
          }
          // A rebuild and a save now and then, not after every one of thousands.
          if (++done % 50 == 0) {
            _rebuild();
            await _save();
          }
          continue;
        }
        final facts = await maker.make(next.path, modifiedMs: next.modifiedMs);
        if (facts.thumb == null) _thumbFailed.add(next.id);
        if (facts.languages == null) _langsFailed.add(next.id);
        _update(next.id, (v) {
          final with_ = v.copyWith(
            thumb: facts.thumb,
            duration: facts.duration > Duration.zero ? facts.duration : null,
            width: facts.width,
            height: facts.height,
          );
          return facts.languages == null ? with_ : with_.withLanguages(facts.languages!);
        });
        // Show pictures as they arrive, a few at a time.
        if (++done % 4 == 0) _rebuild();
      }
    } finally {
      _thumbing = false;
      await maker.dispose();
      if (done > 0) {
        _rebuild();
        await _save();
      }
      await _removeUnusedThumbs();
    }
  }

  /// Sets a thumbnail and length by hand (off-screen preview pictures, which have no engine).
  @visibleForTesting
  void debugSetThumb(String id, String thumb, Duration duration) {
    _update(id, (v) => v.copyWith(thumb: thumb, duration: duration));
    _rebuild();
    _pendingSave = _save();
  }

  void _update(String id, VideoItem Function(VideoItem) change) {
    final i = _scanned.indexWhere((v) => v.id == id);
    if (i >= 0) {
      _scanned[i] = change(_scanned[i]);
      return;
    }
    final r = _remote.indexWhere((v) => v.id == id);
    if (r >= 0) _remote[r] = change(_remote[r]);
  }

  Future<void> _removeUnusedThumbs() async {
    final dir = Directory(thumbDir);
    if (!await dir.exists()) return;
    final used = {for (final v in _scanned) if (v.thumb != null) p.normalize(v.thumb!)};
    await for (final e in dir.list()) {
      if (e is File && !used.contains(p.normalize(e.path))) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
  }

  // ---- edits ----

  /// Sets (or with null / an empty edit, removes) the user's edit to one video.
  Future<void> setEdit(String id, VideoEdit? edit) => setEdits({id: edit});

  /// Several at once (editing several videos together).
  Future<void> setEdits(Map<String, VideoEdit?> edits) async {
    for (final e in edits.entries) {
      final edit = e.value;
      if (edit == null || edit.isEmpty) {
        _edits.remove(e.key);
      } else {
        _edits[e.key] = edit;
      }
    }
    _rebuild();
    await _save();
  }

  // ---- places ----

  /// Remembers how far into video [id] the user got. Near the end counts as watched.
  /// Also learns the length if the scan didn't know it.
  ///
  /// [quiet] (0.2.8): the player's save every few seconds while it plays. The place is kept (and a
  /// server told) but nothing else is told, and it's written to disk at most every
  /// [quietSaveEvery]. The user (2 Nov 2026): "Streaming to the TVs … still [has] stuttering
  /// issues on all videos". Every 5 s the save told every screen showing videos to rebuild
  /// (behind the player, the TV's Videos tab sorting and filtering every video again, Home, the
  /// show's page): about 180 ms on the test TV, with the picture frozen meanwhile, and the
  /// whole file written 2 s later. Pausing, stopping, the end, or becoming watched still tell
  /// everyone at once and save soon.
  void savePlace(String id, Duration position, Duration length, {bool paused = false, bool quiet = false}) {
    final old = _places[id];
    // A server video tells its server where it's got to (0.2.1).
    final shown = _byId[id];
    if (shown != null && isServerVideo(shown)) remote?.progress(shown, position, length, paused: paused);
    final end = isNearEnd(position, length);
    final becameWatched = end && !(old?.watched ?? false);
    _places[id] = VideoPlace(
      position: position,
      watched: end || (old?.watched ?? false),
      updatedMs: DateTime.now().millisecondsSinceEpoch,
    );
    final raw = _rawById[id];
    if (raw != null && length > Duration.zero && (raw.duration - length).abs() > const Duration(seconds: 2)) {
      _update(id, (v) => v.copyWith(duration: length));
      // 0.2.12: while it plays, the new length waits for the next pause or stop (the rebuild
      // sorts and groups every video and redraws every video screen: on the TV, a hitch a few
      // seconds into such a video). Before, it was rebuilt at once.
      _rawById[id] = (_rawById[id] ?? raw).copyWith(duration: length);
      _lengthsWaiting = true;
    }
    if (!quiet || becameWatched) {
      if (_lengthsWaiting) {
        _lengthsWaiting = false;
        _rebuild();
      } else {
        notifyListeners();
      }
    }
    if (quiet && !becameWatched) {
      _saveLater();
    } else {
      _saveSoon();
    }
  }

  /// How often a quiet place save (while a video plays) is written to disk at most (0.2.8).
  static const quietSaveEvery = Duration(seconds: 30);

  /// A playing video's length was corrected and the screens haven't been told yet (0.2.12).
  bool _lengthsWaiting = false;

  /// Marks videos as watched or not (not watched also starts them again from the beginning).
  Future<void> setWatched(Iterable<String> ids, bool watched) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in ids) {
      _places[id] = VideoPlace(
        position: watched ? (_places[id]?.position ?? Duration.zero) : Duration.zero,
        watched: watched,
        updatedMs: now,
      );
    }
    // Server videos: the server is told too (0.2.1).
    final fromServers = [for (final id in ids) if (_byId[id] case final v? when isServerVideo(v)) v];
    if (fromServers.isNotEmpty) remote?.watchedChanged(fromServers, watched);
    notifyListeners();
    await _save();
  }

  @override
  void dispose() {
    _disposed = true;
    _genreTimer?.cancel();
    library.removeListener(_onLibraryChanged);
    library.settings.video.removeListener(_onLibraryChanged);
    library.settings.online.removeListener(_scheduleGenreLookup);
    library.settings.online.removeListener(_scheduleRatingLookup);
    _saveTimer?.cancel();
    super.dispose();
  }

}

/// The value found most often (nulls skipped); null when there's none.
T? mostCommon<T>(Iterable<T?> values) {
  final counts = <T, int>{};
  for (final x in values) {
    if (x != null) counts[x] = (counts[x] ?? 0) + 1;
  }
  if (counts.isEmpty) return null;
  return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
}

/// One place in [VideoLibraryModel] that keeps things by collection key, to move them when
/// films that share a name split apart or join (10 Dec 2026).
class _KeyStore {
  _KeyStore.map(Map<String, Object?> m)
      : has = m.containsKey,
        keys = (() => m.keys.toList()),
        copy = ((from, to) => m[to] = m[from]),
        remove = m.remove;
  _KeyStore.set(Set<String> s)
      : has = s.contains,
        keys = (() => s.toList()),
        copy = ((from, to) => s.add(to)),
        remove = s.remove;

  final bool Function(Object? key) has;
  final List<String> Function() keys;
  final void Function(String from, String to) copy;
  final Object? Function(Object? key) remove;
}

// Ratings found online (Part 7 step 4, 12 Dec 2026; plan: claude/14_RATINGS_AND_NFO_PLAN.md): for
// a film or show with no audience score in its files, its .nfo or on the server. The user chose to
// "look them up online, like genres":
//   - TVmaze (TV series): the show's rating out of 10. No key.
//   - AniList (anime): the average score (out of 100, shown out of 10). No key.
//   - OMDb (films, and shows TVmaze doesn't know): the IMDb rating and the Rotten Tomatoes %.
//     Needs a free key (omdbapi.com) the user types into Settings › Online lookups; it's kept in
//     the system's protected storage and only ever sent to omdbapi.com, over https.
// Only a result whose name matches (VideoGenreLookup.matches) counts; a year picks between remakes.
//
// No Flutter: VideoLibraryModel calls it for collections with no rating.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/video_info.dart' show VideoInfo;
import 'video_genre_lookup.dart' show VideoGenreLookup;

/// What a look-up found.
class RatingFind {
  final double? audience;
  final int? critics;

  /// Where from ("TVmaze", "AniList", "OMDb"), or null for nothing.
  final String? source;

  /// Some service couldn't be asked (no internet, it was down, a wrong key): try again later.
  final bool incomplete;

  const RatingFind({this.audience, this.critics, this.source, this.incomplete = false});

  bool get found => audience != null || critics != null;
}

class VideoRatingLookup {
  final http.Client _http;
  final Duration timeout;

  /// The user's OMDb key, or null (then films aren't looked up).
  final Future<String?> Function() omdbKey;

  VideoRatingLookup({http.Client? client, required this.omdbKey, this.timeout = const Duration(seconds: 15)})
      : _http = client ?? http.Client();

  /// The services to ask for a collection of [type], in order.
  static List<String> orderFor(String? type) => switch (type) {
        'Anime' => const ['AniList', 'TVmaze', 'OMDb'],
        'Films' => const ['OMDb', 'AniList'],
        'TV' => const ['TVmaze', 'OMDb'],
        _ => const ['TVmaze', 'OMDb', 'AniList'],
      };

  /// Looks [name] up on each service in turn and gives the first rating found. [imdbId], when
  /// known, asks OMDb for exactly that title.
  Future<RatingFind> find(String name, {String? type, int? year, String? imdbId}) async {
    final q = VideoGenreLookup.cleanQuery(name);
    if (q.isEmpty) return const RatingFind();
    var incomplete = false;
    for (final s in orderFor(type)) {
      try {
        final r = await switch (s) {
          'TVmaze' => tvmaze(q, year: year),
          'AniList' => anilist(q, year: year),
          'OMDb' => omdb(q, year: year, film: type == 'Films', imdbId: imdbId),
          _ => Future.value(const RatingFind()),
        };
        if (r.found) return r;
      } catch (_) {
        incomplete = true;
      }
    }
    return RatingFind(incomplete: incomplete);
  }

  Future<Object?> _getJson(Uri uri) async {
    final r = await _http
        .get(uri, headers: {'User-Agent': VideoGenreLookup.userAgent, 'Accept': 'application/json'}).timeout(timeout);
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}', Uri(host: uri.host));
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  static int? _yearOf(Object? date) => date is String && date.length >= 4 ? int.tryParse(date.substring(0, 4)) : null;

  // ---- TVmaze ----

  Future<RatingFind> tvmaze(String query, {int? year}) async {
    final hits = await _getJson(Uri.https('api.tvmaze.com', '/search/shows', {'q': query}));
    if (hits is! List) return const RatingFind();
    final shows = [for (final h in hits) if (h is Map && h['show'] is Map) h['show'] as Map];
    for (final strict in [true, false]) {
      for (final show in shows) {
        final y = _yearOf(show['premiered']);
        if (strict && year != null && y == null) continue;
        if (!VideoGenreLookup.matches(query, show['name'] as String?, year: strict ? year : null, foundYear: y)) continue;
        final r = show['rating'] is Map ? VideoInfo.score((show['rating'] as Map)['average']) : null;
        if (r != null) return RatingFind(audience: r, source: 'TVmaze');
      }
    }
    return const RatingFind();
  }

  // ---- AniList ----

  static const _anilistQuery = r'''
query ($search: String) {
  Page(perPage: 8) {
    media(search: $search, type: ANIME, sort: SEARCH_MATCH) {
      title { romaji english native }
      synonyms
      seasonYear
      averageScore
    }
  }
}''';

  Future<RatingFind> anilist(String query, {int? year}) async {
    final r = await _http
        .post(Uri.https('graphql.anilist.co', '/'),
            headers: {
              'User-Agent': VideoGenreLookup.userAgent,
              'Content-Type': 'application/json',
              'Accept': 'application/json'
            },
            body: jsonEncode({'query': _anilistQuery, 'variables': {'search': query}}))
        .timeout(timeout);
    if (r.statusCode == 404) return const RatingFind();
    if (r.statusCode != 200) throw http.ClientException('HTTP ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final media = (((j is Map ? j['data'] : null) as Map?)?['Page'] as Map?)?['media'];
    if (media is! List) return const RatingFind();
    for (final strict in [true, false]) {
      for (final m in media) {
        if (m is! Map) continue;
        final t = m['title'] is Map ? m['title'] as Map : const {};
        final names = [
          t['english'],
          t['romaji'],
          t['native'],
          if (m['synonyms'] is List) ...(m['synonyms'] as List),
        ].whereType<String>();
        final y = m['seasonYear'] is int ? m['seasonYear'] as int : null;
        if (strict && year != null && y == null) continue;
        if (!names.any((n) => VideoGenreLookup.matches(query, n, year: strict ? year : null, foundYear: y))) continue;
        final score = m['averageScore'];
        if (score is num && score > 0) return RatingFind(audience: VideoInfo.score(score / 10), source: 'AniList');
      }
    }
    return const RatingFind();
  }

  // ---- OMDb ----

  /// OMDb's IMDb rating and Rotten Tomatoes % for the title (by [imdbId] when known). Nothing
  /// when there's no key. A refused key counts as "couldn't ask" (incomplete).
  Future<RatingFind> omdb(String query, {int? year, bool film = true, String? imdbId}) async {
    final key = (await omdbKey())?.trim();
    if (key == null || key.isEmpty) return const RatingFind();
    final byId = imdbId != null && RegExp(r'^tt\d{5,10}$').hasMatch(imdbId);
    final j = await _getJson(Uri.https('www.omdbapi.com', '/', {
      'apikey': key,
      if (byId) 'i': imdbId else 't': query,
      if (!byId && year != null) 'y': '$year',
      if (!byId) 'type': film ? 'movie' : 'series',
    }));
    if (j is! Map) return const RatingFind();
    if (j['Response'] != 'True') {
      final error = '${j['Error'] ?? ''}'.toLowerCase();
      if (error.contains('api key') || error.contains('limit')) throw http.ClientException('OMDb: ${j['Error']}');
      return const RatingFind();
    }
    if (!byId) {
      final y = _yearOf(j['Year']);
      if (!VideoGenreLookup.matches(query, j['Title'] as String?, year: year, foundYear: y)) return const RatingFind();
    }
    int? rt;
    if (j['Ratings'] is List) {
      for (final r in j['Ratings'] as List) {
        if (r is Map && r['Source'] == 'Rotten Tomatoes') rt = VideoInfo.percent(r['Value']);
      }
    }
    return RatingFind(audience: VideoInfo.score(j['imdbRating']), critics: rt, source: 'OMDb');
  }
}

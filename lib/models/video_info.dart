// A video's (or a show's) ratings and extra details (10 Dec 2026, Part 7; plan:
// claude/14_RATINGS_AND_NFO_PLAN.md): the audience score out of 10 and the critics' score in %,
// the tagline, studios, director(s), writers, original title, premiere date, IMDb / TMDb ids and
// the cast. Read from .nfo files and Jellyfin; kept on VideoItem (`info` for the video itself,
// `showInfo` for its series from tvshow.nfo or the server's series).

/// One person in the cast: their name, the part they play, and their photo (a picture file
/// HomeTunes downloaded, or null).
class CastMember {
  final String name;
  final String? role;
  final String? photo;
  const CastMember(this.name, {this.role, this.photo});

  Map<String, dynamic> toJson() => {'name': name, 'role': ?role, 'photo': ?photo};

  static CastMember? fromJson(Object? j) {
    if (j is! Map || j['name'] is! String || (j['name'] as String).trim().isEmpty) return null;
    return CastMember((j['name'] as String).trim(),
        role: j['role'] is String ? j['role'] as String : null, photo: j['photo'] is String ? j['photo'] as String : null);
  }

  @override
  bool operator ==(Object other) => other is CastMember && other.name == name && other.role == role && other.photo == photo;
  @override
  int get hashCode => Object.hash(name, role, photo);
}

class VideoInfo {
  /// The audience score, out of 10 (IMDb, TMDb, TVmaze…).
  final double? audience;

  /// The critics' score, in % (Rotten Tomatoes).
  final int? critics;
  final String? tagline;
  final List<String> studios, directors, writers;
  final String? originalTitle;

  /// "2021-10-22", or just the year's part that's known.
  final String? premiered;
  final String? imdbId, tmdbId;
  final List<CastMember> cast;

  const VideoInfo({
    this.audience,
    this.critics,
    this.tagline,
    this.studios = const [],
    this.directors = const [],
    this.writers = const [],
    this.originalTitle,
    this.premiered,
    this.imdbId,
    this.tmdbId,
    this.cast = const [],
  });

  static const none = VideoInfo();

  /// The details the user can edit (Part 7 step 3), by name.
  static const fields = ['audience', 'critics', 'tagline', 'studios', 'directors', 'writers', 'originalTitle', 'premiered', 'cast'];

  Object? valueAt(String field) => switch (field) {
        'audience' => audience,
        'critics' => critics,
        'tagline' => tagline,
        'studios' => studios,
        'directors' => directors,
        'writers' => writers,
        'originalTitle' => originalTitle,
        'premiered' => premiered,
        'cast' => [for (final c in cast) c.toJson()],
        _ => null,
      };

  bool emptyAt(String field) => switch (valueAt(field)) { null => true, final List l => l.isEmpty, _ => false };

  bool get isEmpty =>
      audience == null &&
      critics == null &&
      tagline == null &&
      studios.isEmpty &&
      directors.isEmpty &&
      writers.isEmpty &&
      originalTitle == null &&
      premiered == null &&
      imdbId == null &&
      tmdbId == null &&
      cast.isEmpty;

  /// A score kept to one decimal place, and only when it's a real one (above 0, at most 10).
  static double? score(Object? v) {
    final d = v is num ? v.toDouble() : (v is String ? double.tryParse(v.trim()) : null);
    if (d == null || d.isNaN || d <= 0 || d > 10) return null;
    return (d * 10).round() / 10;
  }

  /// A percentage (0–100), or null.
  static int? percent(Object? v) {
    final d = v is num ? v.toDouble() : (v is String ? double.tryParse(v.trim().replaceAll('%', '')) : null);
    if (d == null || d.isNaN || d < 0 || d > 100) return null;
    return d.round();
  }

  /// What this says, with [other] filling in what it doesn't.
  VideoInfo or(VideoInfo? other) {
    if (other == null || other.isEmpty) return this;
    if (isEmpty) return other;
    return VideoInfo(
      audience: audience ?? other.audience,
      critics: critics ?? other.critics,
      tagline: tagline ?? other.tagline,
      studios: studios.isNotEmpty ? studios : other.studios,
      directors: directors.isNotEmpty ? directors : other.directors,
      writers: writers.isNotEmpty ? writers : other.writers,
      originalTitle: originalTitle ?? other.originalTitle,
      premiered: premiered ?? other.premiered,
      imdbId: imdbId ?? other.imdbId,
      tmdbId: tmdbId ?? other.tmdbId,
      cast: cast.isNotEmpty ? cast : other.cast,
    );
  }

  Map<String, dynamic> toJson() => {
        'audience': ?audience,
        'critics': ?critics,
        'tagline': ?tagline,
        if (studios.isNotEmpty) 'studios': studios,
        if (directors.isNotEmpty) 'directors': directors,
        if (writers.isNotEmpty) 'writers': writers,
        'originalTitle': ?originalTitle,
        'premiered': ?premiered,
        'imdb': ?imdbId,
        'tmdb': ?tmdbId,
        if (cast.isNotEmpty) 'cast': [for (final c in cast) c.toJson()],
      };

  /// Null for nothing (or a wrong shape).
  static VideoInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    List<String> names(Object? v) => v is List ? [for (final x in v) if (x is String && x.trim().isNotEmpty) x.trim()] : const [];
    String? text(Object? v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final info = VideoInfo(
      audience: score(j['audience']),
      critics: percent(j['critics']),
      tagline: text(j['tagline']),
      studios: names(j['studios']),
      directors: names(j['directors']),
      writers: names(j['writers']),
      originalTitle: text(j['originalTitle']),
      premiered: text(j['premiered']),
      imdbId: text(j['imdb']),
      tmdbId: text(j['tmdb']),
      cast: j['cast'] is List ? [for (final c in j['cast'] as List) ?CastMember.fromJson(c)] : const [],
    );
    return info.isEmpty ? null : info;
  }

  @override
  bool operator ==(Object other) => other is VideoInfo && _eq(toJson(), other.toJson());
  @override
  int get hashCode => toJson().toString().hashCode;
}

bool _eq(Object? a, Object? b) {
  if (a is Map && b is Map) return a.length == b.length && a.keys.every((k) => b.containsKey(k) && _eq(a[k], b[k]));
  if (a is List && b is List) return a.length == b.length && [for (var i = 0; i < a.length; i++) i].every((i) => _eq(a[i], b[i]));
  return a == b;
}

/// "Rated 7.8/10" / "92% critics" pieces of a ratings line in words (for places that can only
/// show text, like the TV's lines); empty when there are none.
List<String> ratingTexts(VideoInfo? info) => [
      if (info?.audience case final a?) 'Rated ${a.toStringAsFixed(1)}/10',
      if (info?.critics case final c?) '$c% critics',
    ];

/// An episode's score on its row: "8.4/10".
String? scoreText(VideoInfo? info) => info?.audience == null ? null : '${info!.audience!.toStringAsFixed(1)}/10';

/// The user's changes to ratings and extra details (Part 7 step 3, 12 Dec 2026): what they set
/// ([set]; empty fields mean "as the file / server says") and what they emptied on purpose
/// ([cleared], by field name: [VideoInfo.fields]).
class InfoEdit {
  final VideoInfo set;
  final Set<String> cleared;
  const InfoEdit({this.set = VideoInfo.none, this.cleared = const {}});

  bool get isEmpty => set.isEmpty && cleared.isEmpty;

  /// The names of the fields this edit changes.
  Set<String> get changed => {...cleared, for (final f in VideoInfo.fields) if (!set.emptyAt(f)) f};

  /// [base] as the user wants it. Null when nothing is left.
  VideoInfo? apply(VideoInfo? base) {
    if (isEmpty) return base;
    final b = base ?? VideoInfo.none;
    T pick<T>(String f, T mine, T theirs, T empty) => cleared.contains(f) ? empty : (set.emptyAt(f) ? theirs : mine);
    final out = VideoInfo(
      audience: pick('audience', set.audience, b.audience, null),
      critics: pick('critics', set.critics, b.critics, null),
      tagline: pick('tagline', set.tagline, b.tagline, null),
      studios: pick('studios', set.studios, b.studios, const []),
      directors: pick('directors', set.directors, b.directors, const []),
      writers: pick('writers', set.writers, b.writers, const []),
      originalTitle: pick('originalTitle', set.originalTitle, b.originalTitle, null),
      premiered: pick('premiered', set.premiered, b.premiered, null),
      imdbId: b.imdbId,
      tmdbId: b.tmdbId,
      cast: pick('cast', set.cast, b.cast, const []),
    );
    return out.isEmpty ? null : out;
  }

  /// The edit that turns [original] into [typed] (what the boxes say): only what differs is kept,
  /// and an emptied box is remembered as cleared.
  static InfoEdit fromForm(VideoInfo? original, VideoInfo typed) {
    final o = original ?? VideoInfo.none;
    final keep = <String>{}, clear = <String>{};
    for (final f in VideoInfo.fields) {
      if (_eq(o.valueAt(f), typed.valueAt(f))) continue;
      typed.emptyAt(f) ? clear.add(f) : keep.add(f);
    }
    T only<T>(String f, T v, T empty) => keep.contains(f) ? v : empty;
    return InfoEdit(
      set: VideoInfo(
        audience: only('audience', typed.audience, null),
        critics: only('critics', typed.critics, null),
        tagline: only('tagline', typed.tagline, null),
        studios: only('studios', typed.studios, const []),
        directors: only('directors', typed.directors, const []),
        writers: only('writers', typed.writers, const []),
        originalTitle: only('originalTitle', typed.originalTitle, null),
        premiered: only('premiered', typed.premiered, null),
        cast: only('cast', typed.cast, const []),
      ),
      cleared: clear,
    );
  }

  Map<String, dynamic> toJson() => {
        if (!set.isEmpty) 'set': set.toJson(),
        if (cleared.isNotEmpty) 'cleared': cleared.toList()..sort(),
      };

  static InfoEdit? fromJson(Object? j) {
    if (j is! Map) return null;
    final e = InfoEdit(
      set: VideoInfo.fromJson(j['set']) ?? VideoInfo.none,
      cleared: {for (final c in j['cleared'] is List ? j['cleared'] as List : const []) if (c is String && VideoInfo.fields.contains(c)) c},
    );
    return e.isEmpty ? null : e;
  }
}

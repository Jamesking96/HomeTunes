// Intros, recaps, credits and "next time" previews in a video (19 Dec 2026, Part 9 step 3).
//
// The user: "We need a system that allows for us to skip intros, and credits of medias such as TV
// shows & movies, this should also include providing the "next episode" button as the ending of the
// show starts like Netflix does." The timings are found by the download sorter's segments.py (chosen
// folders only: TV and Anime to start with) and saved beside each video as
// "<video name>.segments.json"; Jellyfin hands them out as media segments through the HomeTunes
// Segments plugin. So:
//   * a video from a folder: [segmentsFromFile] reads the file beside it;
//   * a server video: [segmentsFromJellyfin] reads `GET /MediaSegments/{item}`, kept in [SegmentCache]
//     (video_segments.json) so it isn't asked every time and a downloaded copy still has them offline.
// VideoSession uses them for the Skip intro button and Next episode at the credits.
import 'dart:convert';

/// The kinds of part HomeTunes does something with.
enum SegmentKind {
  intro('Skip intro', 'intro'),
  recap('Skip recap', 'recap'),
  credits('Skip credits', 'credits'),
  preview('Skip preview', 'preview');

  const SegmentKind(this.button, this.word);

  /// What its skip button says.
  final String button;

  /// "intro", "recap"… ("Skipped intro").
  final String word;

  static SegmentKind? named(Object? name) => switch (name) {
        'intro' || 'Intro' => intro,
        'recap' || 'Recap' => recap,
        'credits' || 'Outro' => credits,
        'preview' || 'Preview' => preview,
        _ => null,
      };
}

/// One part of a video.
class VideoSegment {
  final SegmentKind kind;
  final Duration start;
  final Duration end;
  const VideoSegment(this.kind, this.start, this.end);

  /// Whether [at] is inside it.
  bool contains(Duration at) => at >= start && at < end;

  Duration get length => end - start;

  List<Object> toJson() => [kind.name, start.inMilliseconds, end.inMilliseconds];

  static VideoSegment? fromJson(Object? j) {
    if (j is! List || j.length < 3 || j[1] is! int || j[2] is! int) return null;
    final kind = SegmentKind.named(j[0]);
    if (kind == null || (j[2] as int) <= (j[1] as int)) return null;
    return VideoSegment(kind, Duration(milliseconds: j[1] as int), Duration(milliseconds: j[2] as int));
  }

  @override
  bool operator ==(Object other) => other is VideoSegment && other.kind == kind && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(kind, start, end);

  @override
  String toString() => '${kind.name} ${start.inMilliseconds / 1000}–${end.inMilliseconds / 1000}';
}

/// Sorted by start; one of each kind (the first).
List<VideoSegment> _tidy(Iterable<VideoSegment> list) {
  final seen = <SegmentKind>{};
  final sorted = [...list]..sort((a, b) => a.start.compareTo(b.start));
  return [for (final s in sorted) if (seen.add(s.kind)) s];
}

Duration _seconds(Object? x) => Duration(milliseconds: ((x is num ? x.toDouble() : 0) * 1000).round());

/// The segments in a "<video>.segments.json" file (seconds), or none if it can't be read.
List<VideoSegment> segmentsFromFile(String text) {
  try {
    final j = jsonDecode(text);
    final list = j is Map ? j['segments'] : null;
    if (list is! List) return const [];
    final out = <VideoSegment>[];
    for (final s in list) {
      final kind = s is Map ? SegmentKind.named(s['type']) : null;
      if (kind == null) continue;
      final m = s as Map;
      if (_seconds(m['end']) > _seconds(m['start'])) out.add(VideoSegment(kind, _seconds(m['start']), _seconds(m['end'])));
    }
    return _tidy(out);
  } catch (_) {
    return const [];
  }
}

/// The segments in Jellyfin's answer to `GET /MediaSegments/{item}` (ticks: 10,000,000 a second).
List<VideoSegment> segmentsFromJellyfin(Object? json) {
  final items = json is Map ? json['Items'] : null;
  if (items is! List) return const [];
  Duration ticks(Object? t) => Duration(microseconds: t is num ? (t / 10).round() : 0);
  final out = <VideoSegment>[];
  for (final s in items) {
    final kind = s is Map ? SegmentKind.named(s['Type']) : null;
    if (kind == null) continue;
    final m = s as Map;
    if (ticks(m['EndTicks']) > ticks(m['StartTicks'])) out.add(VideoSegment(kind, ticks(m['StartTicks']), ticks(m['EndTicks'])));
  }
  return _tidy(out);
}

/// A server video's segments, as last read: kept so they aren't asked for on every open, and so a
/// downloaded copy has them offline. Saved in video_segments.json (not in backups: they're read again).
class SegmentCache {
  SegmentCache({this.maxAge = const Duration(days: 7)});

  /// How long an answer is trusted before asking the server again.
  final Duration maxAge;

  final Map<String, ({List<VideoSegment> segments, int at})> _byId = {};

  static const fileName = 'video_segments.json';

  /// [id]'s segments and whether they're still fresh; null if never read.
  ({List<VideoSegment> segments, bool fresh})? of(String id, {DateTime? now}) {
    final e = _byId[id];
    if (e == null) return null;
    final age = (now ?? DateTime.now()).millisecondsSinceEpoch - e.at;
    return (segments: e.segments, fresh: age >= 0 && age < maxAge.inMilliseconds);
  }

  void put(String id, List<VideoSegment> segments, {DateTime? now}) =>
      _byId[id] = (segments: segments, at: (now ?? DateTime.now()).millisecondsSinceEpoch);

  Map<String, dynamic> toJson() => {
        for (final e in _byId.entries) e.key: {'at': e.value.at, 's': [for (final s in e.value.segments) s.toJson()]},
      };

  void readFrom(Object? j) {
    if (j is! Map) return;
    for (final e in j.entries) {
      final v = e.value;
      if (e.key is! String || v is! Map || v['at'] is! int) continue;
      _byId[e.key as String] = (
        segments: [for (final s in v['s'] is List ? v['s'] as List : const []) ?VideoSegment.fromJson(s)],
        at: v['at'] as int,
      );
    }
  }
}

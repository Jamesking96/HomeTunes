// Intros, recaps and credits (19 Dec 2026, Part 9 step 3): read from the sorter's file beside a
// video and from Jellyfin's media segments, and kept for server videos (models/video_segments.dart).
// The player's side is in video_session_test.dart ("intros and credits").
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_segments.dart';

void main() {
  test('the file beside a video (seconds), one of each kind, in time order', () {
    final list = segmentsFromFile('''{"version": 1, "length": 1421.3, "segments": [
      {"type": "credits", "start": 1290.0, "end": 1380.5, "source": "chapters"},
      {"type": "intro", "start": 92.0, "end": 181.5, "source": "aniskip"},
      {"type": "intro", "start": 300, "end": 330},
      {"type": "preview", "start": 1380.5, "end": 1421.3},
      {"type": "commercial", "start": 10, "end": 20},
      {"type": "recap", "start": 50, "end": 40}
    ]}''');
    expect(list.map((s) => s.kind), [SegmentKind.intro, SegmentKind.credits, SegmentKind.preview]);
    expect(list.first.start, const Duration(seconds: 92));
    expect(list.first.end, const Duration(milliseconds: 181500));
    expect(list.first.contains(const Duration(seconds: 100)), isTrue);
    expect(list.first.contains(const Duration(milliseconds: 181500)), isFalse);
    expect(segmentsFromFile('not json'), isEmpty);
    expect(segmentsFromFile('{"segments": "no"}'), isEmpty);
  });

  test("Jellyfin's media segments (ticks): Outro is the credits", () {
    final list = segmentsFromJellyfin({
      'Items': [
        {'Type': 'Intro', 'StartTicks': 580000000, 'EndTicks': 1170000000},
        {'Type': 'Outro', 'StartTicks': 6770000000, 'EndTicks': 7060000000},
        {'Type': 'Commercial', 'StartTicks': 10, 'EndTicks': 20},
      ],
      'TotalRecordCount': 3,
    });
    expect(list, const [
      VideoSegment(SegmentKind.intro, Duration(seconds: 58), Duration(seconds: 117)),
      VideoSegment(SegmentKind.credits, Duration(seconds: 677), Duration(seconds: 706)),
    ]);
    expect(segmentsFromJellyfin(null), isEmpty);
  });

  test("a server video's segments are kept for a week, and saved", () {
    final cache = SegmentCache();
    final at = DateTime(2026, 12, 19);
    const segs = [VideoSegment(SegmentKind.intro, Duration(seconds: 5), Duration(seconds: 40))];
    expect(cache.of('jf:s:1', now: at), isNull);
    cache.put('jf:s:1', segs, now: at);
    expect(cache.of('jf:s:1', now: at.add(const Duration(days: 6)))!.fresh, isTrue);
    expect(cache.of('jf:s:1', now: at.add(const Duration(days: 8)))!.fresh, isFalse);
    expect(cache.of('jf:s:1', now: at.add(const Duration(days: 8)))!.segments, segs);
    final again = SegmentCache()..readFrom(cache.toJson());
    expect(again.of('jf:s:1', now: at)!.segments, segs);
    // Asked and none: remembered as none.
    cache.put('jf:s:2', const [], now: at);
    expect((SegmentCache()..readFrom(cache.toJson())).of('jf:s:2', now: at)!.segments, isEmpty);
  });
}

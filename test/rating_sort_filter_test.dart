// Sort › Rating and the Rating / Critics filters (Part 7 step 2, 12 Dec 2026): highest rated
// first and unrated last; "7+" keeps everything rated 7 or more; a show's episodes go by their
// own score, else the show's.
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/state/filters.dart';
import 'package:hometunes/state/video_filters.dart';
import 'package:hometunes/state/video_groups.dart';

VideoItem film(String name, {double? score, int? critics}) => VideoItem(
      id: name,
      path: '/films/$name.mkv',
      title: name,
      collection: name,
      category: 'Films',
      info: score == null && critics == null ? null : VideoInfo(audience: score, critics: critics),
    );

void main() {
  final films = [film('Alien', score: 8.5, critics: 93), film('Cats', score: 2.8, critics: 19), film('Dune', score: 8.0), film('Zed')];

  test('Sort › Rating: highest first, no rating last', () {
    expect(sortVideos(films, VideoSort.rating).single.$2.map((v) => v.title), ['Alien', 'Dune', 'Cats', 'Zed']);
    final collections = [for (final f in films) VideoCollection(name: f.title, videos: [f], category: 'Films')];
    expect(sortCollections(collections, CollectionSort.rating).single.$2.map((c) => c.name), ['Alien', 'Dune', 'Cats', 'Zed']);
  });

  test('Filter › Rating 8+ and Critics 90%+', () {
    expect(ratingFilterValues(8.2), ['8+', '7+', '6+', '5+']);
    expect(ratingFilterValues(null), ['Not rated']);
    expect(filterVideos(films, const Filters({'Rating': '8+'})).map((v) => v.title), ['Alien', 'Dune']);
    expect(filterVideos(films, const Filters({'Rating': 'Not rated'})).map((v) => v.title), ['Zed']);
    expect(filterVideos(films, const Filters({'Critics': '90%+'})).map((v) => v.title), ['Alien']);
  });

  test('an episode goes by its own score, else its show\'s', () {
    VideoItem ep(int e, double? own) => VideoItem(
          id: 'e$e',
          path: '/tv/Silo/e$e.mkv',
          title: 'Episode $e',
          collection: 'Silo',
          season: 1,
          episode: e,
          info: own == null ? null : VideoInfo(audience: own),
          showInfo: const VideoInfo(audience: 8.1),
        );
    expect(videoScore(ep(1, 9.1)), 9.1);
    expect(videoScore(ep(2, null)), 8.1);
    expect(collectionScore(VideoCollection(name: 'Silo', videos: [ep(1, 9.1), ep(2, null)])), 8.1);
  });
}

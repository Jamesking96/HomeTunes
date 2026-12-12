// Ratings found online (Part 7 step 4, 12 Dec 2026): TVmaze for shows, AniList for anime, OMDb
// (with the user's key) for films; only a matching name counts; what's found fills only films and
// shows with no rating, under the user's own; no key, no film look-ups.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/services/video_rating_lookup.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

final asked = <Uri>[];

MockClient fake() => MockClient((r) async {
      asked.add(r.url);
      if (r.url.host == 'api.tvmaze.com') {
        return http.Response(
            jsonEncode([
              {
                'show': {'name': 'Silo', 'premiered': '2023-05-05', 'rating': {'average': 8.1}}
              },
              {
                'show': {'name': 'Silo Stories', 'premiered': '2020-01-01', 'rating': {'average': 9.9}}
              },
            ]),
            200);
      }
      if (r.url.host == 'www.omdbapi.com') {
        if (r.url.queryParameters['apikey'] != 'good') return http.Response(jsonEncode({'Response': 'False', 'Error': 'Invalid API key!'}), 200);
        return http.Response(
            jsonEncode({
              'Response': 'True',
              'Title': 'Heat',
              'Year': '1995',
              'imdbRating': '8.3',
              'Ratings': [
                {'Source': 'Internet Movie Database', 'Value': '8.3/10'},
                {'Source': 'Rotten Tomatoes', 'Value': '88%'},
              ],
            }),
            200);
      }
      return http.Response('[]', 200);
    });

void main() {
  setUp(asked.clear);

  test('TVmaze for a show: the one with the same name', () async {
    final r = await VideoRatingLookup(client: fake(), omdbKey: () async => null).find('Silo', type: 'TV', year: 2023);
    expect(r.audience, 8.1);
    expect(r.source, 'TVmaze');
  });

  test('OMDb for a film: IMDb score and Rotten Tomatoes; nothing without a key; a bad key is "try again"', () async {
    final good = await VideoRatingLookup(client: fake(), omdbKey: () async => 'good').find('Heat', type: 'Films', year: 1995);
    expect(good.audience, 8.3);
    expect(good.critics, 88);
    expect(good.source, 'OMDb');
    asked.clear();
    final none = await VideoRatingLookup(client: fake(), omdbKey: () async => null).find('Heat', type: 'Films', year: 1995);
    expect(none.found, isFalse);
    expect(asked.where((u) => u.host == 'www.omdbapi.com'), isEmpty);
    final bad = await VideoRatingLookup(client: fake(), omdbKey: () async => 'bad').find('Heat', type: 'Films', year: 1995);
    expect(bad.found, isFalse);
    expect(bad.incomplete, isTrue);
  });

  test('the model fills only what has no rating, and never over the user\'s own', () async {
    final dir = Directory.systemTemp.createTempSync('hometunes_rating_lookup');
    final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    final lib = LibraryModel(storage);
    final videos = VideoLibraryModel(storage, lib)..ratingLookup = VideoRatingLookup(client: fake(), omdbKey: () async => 'good');
    VideoItem ep(String show, int e, {VideoInfo? info}) => VideoItem(
        id: 'jf:den:$show$e', path: 'jellyfin://den/$show$e.mkv', title: 'E$e', collection: show, category: 'TV', season: 1, episode: e, showInfo: info);
    videos.setServerVideos('den', [
      ep('Silo', 1),
      ep('Silo', 2),
      ep('Rated', 1, info: const VideoInfo(audience: 5.0)),
      const VideoItem(id: 'jf:den:heat', path: 'jellyfin://den/heat.mkv', title: 'Heat', collection: 'Heat', category: 'Films', year: 1995),
    ]);
    await videos.lookUpMissingRatings(gap: Duration.zero);
    expect(videos.collectionInfo(videos.collectionNamed('Silo')!)!.audience, 8.1);
    expect(videos.foundRatingSourceOf(videos.collectionNamed('Silo')!), 'TVmaze');
    expect(videos.collectionInfo(videos.collectionNamed('Rated')!)!.audience, 5.0);
    final heat = videos.collectionInfo(videos.collectionNamed('Heat')!)!;
    expect(heat.audience, 8.3);
    expect(heat.critics, 88);
    // The user's own wins.
    await videos.setCollectionInfo(videos.collectionNamed('Silo')!, const VideoInfo(audience: 9.5));
    expect(videos.collectionInfo(videos.collectionNamed('Silo')!)!.audience, 9.5);
    await videos.settle();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
}

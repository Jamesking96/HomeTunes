// Live check of reading music from a real Jellyfin (Part 5 step 1, 12 Dec 2026): reads its music
// libraries with HomeTunes' own code, times it, counts what came out and checks one song's stream
// answers with the sign-in in a header. Changes nothing. Needs SERVER, TOKEN and USER:
//   flutter test tool/jellyfin_music_probe_test.dart --dart-define=SERVER=http://<pc>:8096 --dart-define=TOKEN=… --dart-define=USER=…
// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/jellyfin_client.dart';
import 'package:hometunes/state/server_music.dart';
import 'package:http/http.dart' as http;

void main() {
  const server = String.fromEnvironment('SERVER');
  const token = String.fromEnvironment('TOKEN');
  const user = String.fromEnvironment('USER');

  test('reading the music libraries', skip: token.isEmpty ? 'needs SERVER, TOKEN and USER' : null, () async {
    final c = JellyfinClient(baseUrl: server, deviceId: 'hometunes-probe', token: token, userId: user, timeout: const Duration(seconds: 60));
    final views = [for (final v in await c.views()) if (v.holdsMusic) v];
    print('music libraries: ${views.map((v) => v.name).join(', ')}');
    final watch = Stopwatch()..start();
    var songs = 0, noAlbum = 0, covers = 0, noLength = 0;
    final albums = <String>{};
    final ext = <String, int>{};
    String? first;
    for (final v in views) {
      final items = await c.items(parentId: v.id, types: const ['Audio'], fields: JellyfinClient.musicFields);
      for (final j in items) {
        final made = jellyfinTrack(j, serverKey: 'probe', pictureDir: 'x');
        if (made == null) continue;
        songs++;
        first ??= made.track.remoteId;
        if (made.track.album.isEmpty) noAlbum++;
        if (made.cover != null) covers++;
        if (!made.track.hasDuration) noLength++;
        albums.add('${made.track.albumArtist}/${made.track.album}');
        ext[made.ext ?? '?'] = (ext[made.ext ?? '?'] ?? 0) + 1;
      }
    }
    print('read $songs songs in ${watch.elapsedMilliseconds} ms; ${albums.length} albums; $noAlbum with no album; '
        '$covers with a cover; $noLength with no length; types $ext');
    final url = c.audioUri(first!);
    final r = await http.Client().send(http.Request('GET', url)..headers.addAll({...c.mediaHeaders, 'Range': 'bytes=0-1023'}));
    print('stream: ${r.statusCode} ${r.headers['content-type']}; token in address: ${url.toString().contains(token)}');
    expect(r.statusCode, anyOf(200, 206));
    c.close();
  });
}

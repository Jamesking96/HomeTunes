// Live check of the playlist list against a real Jellyfin (Part 8 step 1, 14 Dec 2026): lists the
// playlists the signed-in account may see with HomeTunes' own code (kind, count, public or not),
// and reads the first one's items. Changes nothing. Needs SERVER, TOKEN and USER:
//   flutter test tool/jellyfin_playlists_probe_test.dart --dart-define=SERVER=http://<pc>:8096 --dart-define=TOKEN=… --dart-define=USER=…
// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/jellyfin_client.dart';
import 'package:hometunes/state/server_playlists.dart';

void main() {
  const server = String.fromEnvironment('SERVER');
  const token = String.fromEnvironment('TOKEN');
  const user = String.fromEnvironment('USER');

  test('listing the playlists', skip: token.isEmpty ? 'needs SERVER, TOKEN and USER' : null, () async {
    final c = JellyfinClient(baseUrl: server, deviceId: 'hometunes-probe', token: token, userId: user, timeout: const Duration(seconds: 60));
    final watch = Stopwatch()..start();
    final lists = [for (final j in await c.playlists()) ?ServerPlaylist.fromJellyfin(j)];
    final kinds = <PlaylistKind, int>{};
    var public = 0, unknown = 0;
    for (final p in lists) {
      kinds[p.kind] = (kinds[p.kind] ?? 0) + 1;
      final open = await c.playlistIsPublic(p.id);
      if (open == null) {
        unknown++;
      } else if (open) {
        public++;
      }
    }
    print('${lists.length} playlists in ${watch.elapsedMilliseconds} ms; $kinds; $public public; $unknown not saying');
    if (lists.isNotEmpty) {
      final items = await c.playlistItems(lists.first.id);
      print('"${lists.first.name}": ${items.length} items (${lists.first.count} counted); types ${{for (final i in items) i['Type']}}');
    }
    c.close();
  });
}

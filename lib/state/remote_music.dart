// Songs that come from a Jellyfin server (Part 5 step 1, 12 Dec 2026; plan:
// claude/12_MEDIA_PAGES_REDESIGN_PLAN.md, Part 5): what LibraryModel and the player need from
// whatever brings them in (state/server_music.dart), so neither has to know the server.
//
// Each song is a Track with the id `jfm:<server>:<item>` (the server being its entry in
// Settings › Servers, the item the song on the server), so two servers can never clash and
// nothing else's id looks like one. They have no path: [RemoteMusicSource.streamFor] gives the
// address and the headers to play it with. The sign-in only ever travels in the Authorization
// header, never in an address (the rule since 0.2.1).
import '../models/track.dart';

/// True for a song that comes from a Jellyfin server.
bool isRemoteMusicId(String id) => id.startsWith('jfm:');

/// True for any song streamed from a server: the music server (`server:`) or Jellyfin (`jfm:`).
bool isServerSongId(String id) => id.startsWith('server:') || isRemoteMusicId(id);

/// The id of item [item] on server [server].
String remoteMusicId(String server, String item) => 'jfm:$server:$item';

/// `jfm:<server>:<item>` → (server, item), or null.
({String server, String item})? remoteMusicParts(String id) {
  if (!isRemoteMusicId(id)) return null;
  final parts = id.substring(4).split(':');
  if (parts.length != 2 || parts.any((x) => x.isEmpty)) return null;
  return (server: parts[0], item: parts[1]);
}

/// Where to play or download a Jellyfin song from: its address, and the headers it needs.
typedef RemoteMusicStream = ({String url, Map<String, String> headers, String ext});

/// What brings Jellyfin songs in (JellyfinMusic).
abstract class RemoteMusicSource {
  /// Makes sure [t]'s server is signed in. False when it can't be reached now.
  Future<bool> prepare(Track t);

  /// The address and headers to play [t] from, or null when its server isn't signed in.
  RemoteMusicStream? streamFor(Track t);

  /// Why [t] can't be played or downloaded now, or null.
  String? problemFor(Track t);
}

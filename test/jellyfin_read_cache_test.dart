// Part 8 (14 Dec 2026): faster Jellyfin reads. A pretend Jellyfin that honours the light list,
// "changed since" and "by id" questions: the first read is full; later ones ask for the light list
// and what changed, and give the same answer a full read would (changes, deletions, places, and
// new items even when the clocks disagree); a full read again after a day or when the details
// asked for change; nothing kept is used for another account.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/jellyfin_client.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/jellyfin_read_cache.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

class FakeJellyfin {
  /// id → (name, when the server saved it, watched, detail).
  final items = <String, ({String name, DateTime saved, bool watched, String detail})>{};
  final asked = <Map<String, String>>[];

  void put(String id, String name, DateTime saved, {bool watched = false, String detail = 'a'}) =>
      items[id] = (name: name, saved: saved, watched: watched, detail: detail);

  late final client = MockClient((r) async {
    if (r.url.path != '/Items') return http.Response('', 404);
    final q = r.url.queryParameters;
    asked.add(q);
    final light = q['enableImages'] == 'false';
    final since = q['minDateLastSaved'] == null ? null : DateTime.parse(q['minDateLastSaved']!);
    final ids = q['ids']?.split(',');
    final list = [
      for (final e in (items.entries.toList()..sort((a, b) => a.value.name.compareTo(b.value.name))))
        if ((since == null || e.value.saved.isAfter(since)) && (ids == null || ids.contains(e.key)))
          {
            'Id': e.key,
            'Name': e.value.name,
            'Type': 'Audio',
            'UserData': {'Played': e.value.watched},
            if (!light) 'Detail': e.value.detail,
          },
    ];
    final start = int.parse(q['startIndex'] ?? '0'), limit = int.parse(q['limit'] ?? '200');
    final page = list.skip(start).take(limit).toList();
    return http.Response(jsonEncode({'Items': page, 'TotalRecordCount': list.length}), 200,
        headers: {'content-type': 'application/json'});
  });
}

/// A server that takes [slow] over any page bigger than [most].
MockClient slowServer(int total, {required int most, required List<Map<String, String>> asked}) => MockClient((r) async {
      final q = r.url.queryParameters;
      asked.add(q);
      final start = int.parse(q['startIndex']!), limit = int.parse(q['limit']!);
      if (limit > most) await Future<void>.delayed(const Duration(milliseconds: 400));
      return http.Response(
        jsonEncode({
          'Items': [for (var i = start; i < total && i < start + limit; i++) {'Id': '$i', 'Name': 'Item $i'}],
          'TotalRecordCount': total,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

void main() {
  late Directory dir;
  late Storage storage;
  late FakeJellyfin server;
  late JellyfinClient c;
  late JellyfinReadCache cache;
  var clock = DateTime.utc(2026, 12, 14, 20);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hometunes_jf_cache');
    storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
    server = FakeJellyfin();
    c = JellyfinClient(baseUrl: 'http://10.0.0.5:8096', deviceId: 'dev', token: 't', userId: 'u', httpClient: server.client);
    clock = DateTime.utc(2026, 12, 14, 20);
    cache = JellyfinReadCache(storage)..now = () => clock.millisecondsSinceEpoch;
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<List<Map<String, dynamic>>> read({List<String> fields = const ['Detail']}) =>
      cache.items(c, serverId: 'srv', key: 'music-songs', parentId: 'music', types: const ['Audio'], fields: fields);

  List<String> names(List<Map<String, dynamic>> l) => [for (final j in l) j['Name'] as String];

  group('a page the server takes too long over (0.2.35, on the test TV, 27 Dec)', () {
    JellyfinClient client(MockClient m) => JellyfinClient(
        baseUrl: 'http://10.0.0.5:8096', deviceId: 'dev', token: 't', userId: 'u', httpClient: m, listTimeout: const Duration(milliseconds: 100));

    test('is asked for again in smaller pages, and nothing is missed or doubled', () async {
      final asked = <Map<String, String>>[];
      final all = await client(slowServer(230, most: 40, asked: asked)).items(parentId: 'films', types: const ['Movie'], pageSize: 200);
      expect([for (final x in all) x['Id']], [for (var i = 0; i < 230; i++) '$i']);
      expect([for (final q in asked) (q['startIndex'], q['limit'])].take(3), [('0', '200'), ('0', '40'), ('40', '40')]);
    });

    test('and still too long: says so, not that there was no answer', () async {
      final asked = <Map<String, String>>[];
      await expectLater(
        client(slowServer(230, most: 1, asked: asked)).items(parentId: 'films', types: const ['Movie'], pageSize: 200),
        throwsA(isA<JellyfinException>().having((e) => e.message, 'message', contains('taking too long')).having((e) => e.timedOut, 'timedOut', isTrue)),
      );
      expect(asked, hasLength(2)); // once more, not for ever
    });

    test('lists with the cast are asked for in smaller pages', () async {
      server.put('a', 'A', clock);
      await read(fields: const ['Overview', 'People']);
      expect(server.asked.single['limit'], '${JellyfinReadCache.castPage}');
      await read();
      expect(server.asked.last['limit'], '${JellyfinReadCache.fullPage}');
    });
  });

  test('the first read is full; a quiet re-read asks for the light list and changes only, and gets the same', () async {
    final old = clock.subtract(const Duration(days: 30));
    for (var i = 0; i < 5; i++) {
      server.put('s$i', 'Song $i', old);
    }
    final first = await read();
    expect(cache.lastRead['music-songs'], 'full');
    expect(first, hasLength(5));
    server.asked.clear();
    clock = clock.add(const Duration(minutes: 30));
    final again = await read();
    expect(cache.lastRead['music-songs'], 'changes');
    expect(names(again), names(first));
    expect(again.every((j) => j['Detail'] == 'a'), isTrue);
    expect(server.asked.where((q) => q['enableImages'] == 'false'), hasLength(1));
    expect(server.asked.where((q) => q['minDateLastSaved'] != null), hasLength(1));
    expect(server.asked.where((q) => q['ids'] != null), isEmpty);
  });

  test('changes, deletions, new items and places come through as a full read would give them', () async {
    final old = clock.subtract(const Duration(days: 30));
    server.put('s1', 'A', old);
    server.put('s2', 'B', old);
    server.put('s3', 'C', old);
    await read();
    clock = clock.add(const Duration(hours: 1));
    server.put('s1', 'A', clock.subtract(const Duration(minutes: 5)), detail: 'changed');
    server.items.remove('s2');
    // Watched on another device: the place changes, the item itself isn't saved again.
    server.put('s3', 'C', old, watched: true);
    // Added, but the server's clock is behind this device's: "changed since" misses it.
    server.put('s4', 'D', old);
    final got = await read();
    expect(names(got), ['A', 'C', 'D']);
    expect(got[0]['Detail'], 'changed');
    expect((got[1]['UserData'] as Map)['Played'], isTrue);
    expect(got[2]['Detail'], 'a');
    expect(server.asked.last['ids'], 's4');
  });

  test('kept between runs; a full read again after a day, or when other details are asked for', () async {
    server.put('s1', 'A', clock.subtract(const Duration(days: 30)));
    await read();
    final next = JellyfinReadCache(storage)..now = () => clock.add(const Duration(hours: 2)).millisecondsSinceEpoch;
    await next.items(c, serverId: 'srv', key: 'music-songs', parentId: 'music', types: const ['Audio'], fields: const ['Detail']);
    expect(next.lastRead['music-songs'], 'changes');
    clock = clock.add(const Duration(hours: 25));
    await read();
    expect(cache.lastRead['music-songs'], 'full');
    clock = clock.add(const Duration(minutes: 5));
    await read(fields: const ['Detail', 'Genres']);
    expect(cache.lastRead['music-songs'], 'full');
  });

  test('forgetting a server deletes what was kept, so the next read is full', () async {
    server.put('s1', 'A', clock.subtract(const Duration(days: 30)));
    await read();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(File(p.join(storage.root.path, JellyfinReadCache.fileName('srv', 'music-songs'))).existsSync(), isTrue);
    await cache.forget('srv');
    expect(File(p.join(storage.root.path, JellyfinReadCache.fileName('srv', 'music-songs'))).existsSync(), isFalse);
    await read();
    expect(cache.lastRead['music-songs'], 'full');
  });

  test('a refusal says which request and the server\'s reason, never the sign-in', () async {
    final refusing = MockClient((r) async => http.Response(
        jsonEncode({
          'title': 'One or more validation errors occurred.',
          'errors': {'limit': ['The value \'99999\' is not valid.']},
        }),
        400,
        headers: {'content-type': 'application/problem+json'}));
    final c2 = JellyfinClient(baseUrl: 'http://10.0.0.5:8096', deviceId: 'dev', token: 'secret-token', userId: 'u', httpClient: refusing);
    try {
      await c2.items(parentId: 'music', types: const ['Audio']);
      fail('should have been refused');
    } on JellyfinException catch (e) {
      expect(e.status, 400);
      expect(e.message, contains('replied 400 to GET /Items'));
      expect(e.message, contains('limit: The value \'99999\' is not valid.'));
      expect(e.message, isNot(contains('secret-token')));
      expect(e.message, isNot(contains('userId')));
    }
    expect(JellyfinClient.refusalReason(''), isNull);
    expect(JellyfinClient.refusalReason('<html>Bad</html>'), isNull);
    expect(JellyfinClient.refusalReason('Bad things'), 'Bad things');
  });
}


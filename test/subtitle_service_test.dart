import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/subtitle_service_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('the service sits beside the Jellyfin server, on its own port', () {
    expect('${SubtitleServiceClient.besideJellyfin('http://10.0.0.5:8096')}', 'http://10.0.0.5:8097');
    expect('${SubtitleServiceClient.besideJellyfin('https://media.example.org')}', 'http://media.example.org:8097');
    expect(SubtitleServiceClient.besideJellyfin(null), isNull);
    expect(SubtitleServiceClient.besideJellyfin('nonsense'), isNull);
  });

  test('status, find and make talk to the PC as expected', () async {
    final asked = <String>[];
    final client = MockClient((r) async {
      asked.add('${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''} ${r.body}');
      return switch (r.url.path) {
        '/video' => http.Response(jsonEncode({
            'langs': {'eng': 'none'},
            'job': {'state': 'making', 'percent': 42, 'message': '42%'},
            'engine': true,
          }), 200),
        '/find' => http.Response(jsonEncode({'result': {'eng': 'found', 'pol': 'none'}}), 200),
        '/make' => http.Response(jsonEncode({'state': 'queued'}), 200),
        _ => http.Response('{"error": "not found"}', 404),
      };
    });
    final s = SubtitleServiceClient(Uri.parse('http://pc:8097'), client: client);

    final st = await s.status('abc');
    expect(st.langs, {'eng': 'none'});
    expect(st.engine, isTrue);
    expect(st.job!.busy, isTrue);
    expect(st.job!.label, 'Making on the PC… 42%');

    expect(await s.find('abc', langs: ['eng', 'pol']), {'eng': 'found', 'pol': 'none'});
    expect((await s.make('abc')).state, 'queued');
    expect(asked, [
      'GET /video?id=abc ',
      'POST /find {"id":"abc","langs":["eng","pol"]}',
      'POST /make {"id":"abc"}',
    ]);
  });

  test('the PC\'s error message comes through', () async {
    final s = SubtitleServiceClient(Uri.parse('http://pc:8097'),
        client: MockClient((_) async => http.Response('{"error": "busy checking; try again shortly"}', 409)));
    await expectLater(s.find('abc'), throwsA(isA<SubtitleServiceException>().having((e) => e.code, 'code', 409)
        .having((e) => e.message, 'message', 'busy checking; try again shortly')));
  });
}

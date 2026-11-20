// The PC's subtitle service (HomeTunes Subtitles, 20 Nov 2026): a small program on the PC that
// runs Jellyfin beside it. It checks the Jellyfin videos for subtitles, finds missing ones online
// (Open Subtitles, through Jellyfin) and makes them from the sound with Whisper. HomeTunes asks it
// for one video at a time: what it knows, "find them now", and "make them".
//
// It answers on the Jellyfin server's machine, port 8097, home network only; there's no sign-in.
// It's given Jellyfin's own item id (the `<item>` of `jf:<server>:<item>`).
import 'dart:convert';

import 'package:http/http.dart' as http;

/// What the PC's subtitle service knows about one video.
class SubtitleServiceStatus {
  const SubtitleServiceStatus({this.langs = const {}, this.job, this.engine = false});

  /// Per language (`eng`, `pol`, `spa`, `ger`): has, found, none (nothing online), made, making, failed.
  final Map<String, String> langs;

  /// The making job, if there is one.
  final SubtitleJob? job;

  /// Whether the PC can make subtitles (its Whisper engine is installed).
  final bool engine;

  factory SubtitleServiceStatus.fromJson(Map<String, dynamic> j) => SubtitleServiceStatus(
        langs: {for (final e in ((j['langs'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'},
        job: j['job'] is Map ? SubtitleJob.fromJson((j['job'] as Map).cast<String, dynamic>()) : null,
        engine: j['engine'] == true,
      );
}

/// Making subtitles for one video on the PC.
class SubtitleJob {
  const SubtitleJob({required this.state, this.percent = 0, this.message = ''});

  /// queued, making, done, failed or stopped.
  final String state;
  final int percent;
  final String message;

  bool get busy => state == 'queued' || state == 'making';

  /// For a person: "Waiting on the PC", "Making on the PC… 40%", "Made", "Couldn't make them".
  String get label => switch (state) {
        'queued' => 'Waiting on the PC',
        'making' => 'Making on the PC… $percent%',
        'done' => 'Made: reopen the video to use them',
        'failed' => 'Couldn\'t make them',
        'stopped' => 'Stopped',
        _ => state,
      };

  factory SubtitleJob.fromJson(Map<String, dynamic> j) => SubtitleJob(
        state: '${j['state'] ?? ''}',
        percent: (j['percent'] as num?)?.round() ?? 0,
        message: '${j['message'] ?? ''}',
      );
}

class SubtitleServiceClient {
  SubtitleServiceClient(this.base, {http.Client? client}) : _http = client ?? http.Client();

  /// `http://<the Jellyfin machine>:8097`.
  final Uri base;
  final http.Client _http;

  static const port = 8097;

  /// The service beside a Jellyfin server at [jellyfinBase] (same machine, its own port).
  static Uri? besideJellyfin(String? jellyfinBase) {
    final u = jellyfinBase == null ? null : Uri.tryParse(jellyfinBase);
    if (u == null || u.host.isEmpty) return null;
    return Uri(scheme: 'http', host: u.host, port: port);
  }

  Future<Map<String, dynamic>> _get(String path, Map<String, String> q) async {
    final r = await _http.get(base.replace(path: path, queryParameters: q)).timeout(const Duration(seconds: 6));
    if (r.statusCode != 200) throw SubtitleServiceException(r.statusCode, r.body);
    return (jsonDecode(r.body) as Map).cast<String, dynamic>();
  }

  Future<Map<String, dynamic>> _post(String path, Object body, {Duration timeout = const Duration(seconds: 10)}) async {
    final r = await _http
        .post(base.replace(path: path), headers: {'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(timeout);
    if (r.statusCode != 200) throw SubtitleServiceException(r.statusCode, r.body);
    return (jsonDecode(r.body) as Map).cast<String, dynamic>();
  }

  Future<SubtitleServiceStatus> status(String itemId) async =>
      SubtitleServiceStatus.fromJson(await _get('/video', {'id': itemId}));

  /// Looks online now. Per language: has, found, none, quota (today's downloads are used up) or error.
  Future<Map<String, String>> find(String itemId, {List<String> langs = const ['eng']}) async {
    final j = await _post('/find', {'id': itemId, 'langs': langs}, timeout: const Duration(minutes: 3));
    return {for (final e in ((j['result'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}'};
  }

  /// Asks the PC to make English subtitles from the sound.
  Future<SubtitleJob> make(String itemId) async => SubtitleJob.fromJson(await _post('/make', {'id': itemId}));

  Future<void> stop(String itemId) async => _post('/make/stop', {'id': itemId});
}

class SubtitleServiceException implements Exception {
  SubtitleServiceException(this.code, this.body);
  final int code;
  final String body;

  String get message {
    try {
      final e = (jsonDecode(body) as Map)['error'];
      if (e != null) return '$e';
    } catch (_) {}
    return 'The PC answered $code';
  }

  @override
  String toString() => message;
}

/// Language names for the find results.
const subtitleLanguageNames = {'eng': 'English', 'pol': 'Polish', 'spa': 'Spanish', 'ger': 'German'};

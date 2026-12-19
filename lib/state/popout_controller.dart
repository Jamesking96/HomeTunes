// The pop-out player, from the main window's side (19 Dec 2026, Part 9 step 4).
//
// The user: "a popout mode for videos, this is where we have a new scaleable poped out version of the
// video playing that only has the core features we need to watch the video, this like how popout
// windows work on chrome and other browsers with youtube"; their choice: a separate window on the PC.
//
// [popOut] makes the window (desktop_multi_window: its own engine and player, ui/popout/popout_app.dart)
// and runs a VideoSession here with a [PopoutVideoEngine] that drives the pop-out's player. So places,
// Skip intro, Next episode, the remembered tracks and the bottom bar work as on the video page. What
// the pop-out should draw over the picture goes to it as "ui"; its buttons come back as "action".
// Back to HomeTunes closes it and opens the video page where it got to; closing it saves the place.
// Where it was on screen is kept in popout.json for next time.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/video_item.dart';
import '../services/engine/popout_video_engine.dart';
import '../services/playback_log.dart';
import 'equalizer_model.dart';
import 'now_watching.dart';
import 'player_model.dart';
import 'video_library_model.dart';
import 'video_session.dart';
import 'video_shuffle.dart';

// The pop-out window's side uses the same channel and track format (ui/ reaches the engine layer
// only through here: test/layer_rules_test.dart).
export '../services/engine/popout_video_engine.dart' show popoutChannel, trackToMap;

/// What the pop-out window is told when it's made (its "arguments").
class PopoutStart {
  const PopoutStart({this.title = '', this.aspect = 16 / 9, this.bounds});
  final String title;
  final double aspect;

  /// Where it was last time: [x, y, w, h] in screen pixels.
  final List<int>? bounds;

  String encode() => jsonEncode({'popout': 2, 'title': title, 'aspect': aspect, 'bounds': ?bounds});

  static PopoutStart? decode(String s) {
    try {
      final j = jsonDecode(s);
      if (j is! Map || j['popout'] != 2) return null;
      final b = j['bounds'];
      return PopoutStart(
        title: (j['title'] as String?) ?? '',
        aspect: (j['aspect'] as num?)?.toDouble() ?? 16 / 9,
        bounds: b is List && b.length == 4 && b.every((x) => x is int) ? b.cast<int>() : null,
      );
    } catch (_) {
      return null;
    }
  }
}

class PopoutController extends ChangeNotifier {
  PopoutController({required this.videos, required this.music, this.watching, this.equalizer, this.onBackToApp});

  final VideoLibraryModel videos;
  final PlayerModel music;
  final NowWatching? watching;
  final EqualizerModel? equalizer;

  /// Back to HomeTunes: open the video page for this video (main.dart).
  void Function(VideoItem v, VideoShuffle? shuffle)? onBackToApp;

  /// Switched off for the 0.2.24 release (19 Dec 2026): after the pop-out closed, the main window
  /// stopped taking clicks (and HomeTunes sometimes went away). With this false, no Pop out button,
  /// menu entry or key shows anywhere. Turn back on once that's fixed.
  static const bool switchedOn = false;

  /// Only on the PC (and not in tests).
  static bool get available =>
      switchedOn && Platform.isWindows && !Platform.environment.containsKey('FLUTTER_TEST');

  static const _boundsFile = 'popout.json';

  VideoSession? _session;
  PopoutVideoEngine? _engine;
  Completer<void>? _ready;
  bool _ending = false;

  /// The video playing in the pop-out, if one is open.
  VideoSession? get session => _session;
  bool get active => _session != null;

  /// Opens [videoId] in the pop-out (closing one already open), carrying on from its place.
  Future<bool> popOut(String videoId, {VideoShuffle? shuffle}) async {
    if (!available) return false;
    final v = videos.byId(videoId);
    if (v == null) return false;
    if (active) await _end(closeWindow: true);
    _ready = Completer<void>();
    await popoutChannel.setMethodCallHandler(_handle);
    List<int>? bounds;
    try {
      final saved = await videos.storage.read(_boundsFile);
      final b = saved is Map ? saved['bounds'] : null;
      if (b is List && b.length == 4 && b.every((x) => x is int)) bounds = b.cast<int>();
    } catch (_) {}
    final w = v.width, h = v.height;
    final start = PopoutStart(
      title: [?v.episodeLabel, v.title].join(' · '),
      aspect: w != null && h != null && w > 0 && h > 0 ? w / h : 16 / 9,
      bounds: bounds,
    );
    try {
      await WindowController.create(WindowConfiguration(arguments: start.encode(), hiddenAtLaunch: false));
      await _ready!.future.timeout(const Duration(seconds: 15));
    } catch (e) {
      PlaybackLog.add('Pop-out: the window didn\'t start ($e)');
      await popoutChannel.setMethodCallHandler(null);
      return false;
    }
    final engine = _engine = PopoutVideoEngine();
    _session = VideoSession(
      engine: engine,
      videos: videos,
      music: music,
      videoId: videoId,
      watching: watching,
      equalizer: equalizer,
      shuffle: shuffle,
      onOpenPage: () => unawaited(_cmd('focus')),
    )..addListener(_sendUi);
    PlaybackLog.add('Pop-out: "${v.title}"');
    notifyListeners();
    return true;
  }

  Future<Object?> _cmd(String name, [Object? args]) async {
    try {
      return await popoutChannel.invokeMethod<Object?>('cmd', {'name': name, 'args': args});
    } catch (_) {
      return null;
    }
  }

  /// What the pop-out should draw over the picture.
  @visibleForTesting
  Map<String, Object?> uiState() {
    final s = _session;
    if (s == null) return const {};
    final v = videos.byId(s.id);
    final next = s.upNext;
    return {
      'title': v == null ? '' : [?v.episodeLabel, v.title].join(' · '),
      'problem': s.problem,
      'opening': s.opening,
      'skip': s.skippable?.kind.button,
      'autoSkip': s.autoSkip,
      'skipped': s.skipped == null ? null : 'Skipped ${s.skipped!.segment.kind.word}',
      'hasNext': s.neighbour(s.id, forward: true) != null,
      'subtitlesOn': s.sid != 'no' && s.subtitleTracks.any((t) => t.isReal),
      if (next != null)
        'upNext': {
          'heading': s.upNextAtCredits
              ? (s.countdown > 0 ? 'Next episode in ${s.countdown} s' : 'Next episode')
              : 'Up next in ${s.countdown} s',
          'title': [?next.episodeLabel, next.title].join(' · '),
          'cancel': s.upNextAtCredits ? 'Watch credits' : 'Cancel',
          'play': s.upNextAtCredits ? 'Next episode' : 'Play now',
        },
    };
  }

  Map<String, Object?>? _lastUi;

  void _sendUi() {
    final ui = uiState();
    if (mapEquals(ui, _lastUi)) return;
    _lastUi = ui;
    unawaited(popoutChannel.invokeMethod<void>('ui', ui).catchError((_) {}));
  }

  Future<dynamic> _handle(MethodCall call) async {
    final a = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'ready':
        if (!(_ready?.isCompleted ?? true)) _ready!.complete();
        _lastUi = null;
        _sendUi();
      case 'event':
        final type = '${a['type']}';
        if (type == 'firstFrame') {
          _session?.shown();
        } else {
          _engine?.handleEvent(type, a['value']);
        }
      case 'action':
        await _action('${a['name']}', a);
    }
    return null;
  }

  Future<void> _action(String name, Map a) async {
    final s = _session;
    if (s == null) return;
    switch (name) {
      case 'skip':
        s.skipSegment();
      case 'undo':
        s.undoSkip();
      case 'next':
        s.jump(forward: true);
      case 'previous':
        s.jump(forward: false);
      case 'back10':
        s.skip(forward: false);
      case 'forward10':
        s.skip(forward: true);
      case 'playUpNext':
        s.playUpNextNow();
      case 'cancelUpNext':
        s.cancelUpNext();
      case 'subtitles':
        final real = [for (final t in s.subtitleTracks) if (t.isReal && !t.id.startsWith('burn:')) t];
        await s.chooseSubtitles(s.sid != 'no' || real.isEmpty ? null : real.first);
      case 'back':
        await _saveBounds(a['bounds']);
        final id = s.id, shuffle = s.shuffle;
        await _end(closeWindow: true);
        final v = videos.byId(id);
        if (v != null) onBackToApp?.call(v, shuffle);
      case 'closed':
        await _saveBounds(a['bounds']);
        await _end(closeWindow: false);
    }
  }

  Future<void> _saveBounds(Object? b) async {
    if (b is List && b.length == 4 && b.every((x) => x is int)) {
      await videos.storage.write(_boundsFile, {'bounds': b});
    }
  }

  @override
  void dispose() {
    // Someone else picked (profiles) or the app is closing: the pop-out goes too.
    if (active) unawaited(_end(closeWindow: true));
    super.dispose();
  }

  /// Closes the pop-out (the place and where the window was are saved).
  Future<void> close() => _end(closeWindow: true, askBounds: true);

  /// Brings the pop-out's window to the front (the bottom bar's video is pressed while it plays
  /// in the pop-out).
  Future<void> show() async {
    if (active) await _cmd('focus');
  }

  /// "Back here" from the main window (the bottom bar): the pop-out closes and the video's page
  /// opens in HomeTunes at the same place, as Back to HomeTunes in the pop-out does.
  Future<void> bringBack() async {
    final s = _session;
    if (s == null) return;
    final id = s.id, shuffle = s.shuffle;
    await _end(closeWindow: true, askBounds: true);
    final v = videos.byId(id);
    if (v != null) onBackToApp?.call(v, shuffle);
  }

  /// [askBounds]: HomeTunes is closing it (not the pop-out itself), so ask the window where it is
  /// first, for next time. The place is saved before anything is awaited, so a video page opened
  /// straight after (video_player_screen.dart) carries on from it.
  Future<void> _end({required bool closeWindow, bool askBounds = false}) async {
    if (_ending) return;
    _ending = true;
    try {
      final s = _session;
      _session = null;
      if (s != null) {
        s.removeListener(_sendUi);
        s.savePlace();
        s.dispose();
      }
      if (closeWindow && askBounds) await _saveBounds(await _cmd('bounds'));
      if (closeWindow) await _cmd('close');
      await _engine?.dispose();
      _engine = null;
      await popoutChannel.setMethodCallHandler(null);
      notifyListeners();
    } finally {
      _ending = false;
    }
  }
}

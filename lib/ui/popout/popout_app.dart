// The pop-out player's window (19 Dec 2026, Part 9 step 4).
//
// The user: "a popout mode for videos ... a new scaleable poped out version of the video playing that
// only has the core features we need to watch the video, this like how popout windows work on chrome
// and other browsers with youtube". On the PC it's a second window (desktop_multi_window), running
// this file in its own Flutter engine with its own video player. The main window decides what plays
// (state/popout_controller.dart drives this player through services/engine/popout_video_engine.dart);
// this window only:
//   * runs its player on the main window's commands ("cmd") and reports what it does ("event");
//   * draws the picture, and over it, while the mouse is on the window: the title, Back to HomeTunes
//     and close at the top; the progress bar, back / play-pause / forward, next, volume and subtitles
//     at the bottom; Skip intro and Up next / Next episode from the main window ("ui");
//   * is borderless and always on top, keeps the picture's shape when its edges are dragged, moves by
//     dragging the picture, and snaps into a corner of the screen (windows/runner/popout_window.cpp).
// Double-click or Esc: back to HomeTunes. Space: play / pause. ← →: back / forward. M: mute. N: next.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../services/engine/engines.dart';
import '../../services/engine/video_engine.dart';
import '../../state/popout_controller.dart' show PopoutStart, popoutChannel, trackToMap;

const _windowChannel = MethodChannel('hometunes/popout_window');

/// The pop-out window's app.
class PopoutApp extends StatefulWidget {
  const PopoutApp({super.key, required this.start});
  final PopoutStart start;

  @override
  State<PopoutApp> createState() => _PopoutAppState();
}

class _PopoutAppState extends State<PopoutApp> {
  late final MediaKitVideoEngine _engine = MediaKitVideoEngine(createEngine(EngineUse.videoPage));
  late final VideoController _controller = VideoController(_engine.player);
  final _subs = <StreamSubscription<dynamic>>[];
  final _focus = FocusNode(debugLabel: 'pop-out');
  Map<Object?, Object?> _ui = const {};
  bool _shown = true;
  Timer? _hide;
  double _volumeBeforeMute = 100;
  bool _closing = false;

  Player get _player => _engine.player;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  Future<void> _start() async {
    final s = widget.start;
    final b = s.bounds;
    try {
      await _windowChannel.invokeMethod('setup', {
        'aspect': s.aspect,
        if (b != null) ...{'x': b[0], 'y': b[1], 'w': b[2], 'h': b[3]} else ...{'w': 480},
      });
    } catch (_) {}
    // Closed from Windows (Alt+F4, the taskbar): close it the usual way, telling HomeTunes.
    _windowChannel.setMethodCallHandler((call) async {
      if (call.method == 'closeRequested') unawaited(_close(tell: true));
    });
    await prepareEngine(_player, EngineUse.videoPage);
    void send(String type, Object? value) =>
        unawaited(popoutChannel.invokeMethod<void>('event', {'type': type, 'value': value}).catchError((_) {}));
    _subs.addAll([
      _player.stream.position.listen((p) => send('position', p.inMilliseconds)),
      _player.stream.playing.listen((p) => send('playing', p)),
      _player.stream.buffering.listen((p) => send('buffering', p)),
      _player.stream.duration.listen((d) => send('duration', d.inMilliseconds)),
      _player.stream.volume.listen((v) => send('volume', v)),
      _player.stream.rate.listen((r) => send('rate', r)),
      _player.stream.audioParams.listen((a) => send('sampleRate', a.sampleRate)),
      _player.stream.tracks.listen((_) => send('tracks', {
            'audio': [for (final t in _engine.audioTracks) trackToMap(t)],
            'subtitles': [for (final t in _engine.subtitleTracks) trackToMap(t)],
          })),
      _player.stream.track.listen((_) => send('track', null)),
      _player.stream.completed.listen((c) => send('completed', c)),
      _player.stream.error.listen((e) => send('error', e)),
      // The picture's shape: the window follows it.
      _player.stream.width.listen((_) => _followShape()),
      // Redraw the bar and buttons.
      _player.stream.position.listen((_) {
        if (mounted && _shown) setState(() {});
      }),
      _player.stream.playing.listen((_) {
        if (mounted) setState(() {});
      }),
    ]);
    _controller.waitUntilFirstFrameRendered.then((_) => send('firstFrame', null));
    await popoutChannel.setMethodCallHandler(_handle);
    await popoutChannel.invokeMethod<void>('ready');
    _poke();
  }

  void _followShape() {
    final w = _player.state.width, h = _player.state.height;
    if (w != null && h != null && w > 0 && h > 0) {
      unawaited(_windowChannel.invokeMethod('aspect', w / h).catchError((_) {}));
    }
  }

  Future<dynamic> _handle(MethodCall call) async {
    if (call.method == 'ui') {
      if (mounted) setState(() => _ui = call.arguments is Map ? call.arguments as Map : const {});
      return null;
    }
    if (call.method != 'cmd') return null;
    final m = call.arguments is Map ? call.arguments as Map : const {};
    final a = m['args'];
    switch ('${m['name']}') {
      case 'open':
        final o = a as Map;
        final headers = (o['headers'] as Map?)?.map((k, v) => MapEntry('$k', '$v'));
        final start = o['startMs'] is int ? Duration(milliseconds: o['startMs'] as int) : null;
        await _engine.open('${o['path']}', start: start, headers: headers);
      case 'play':
        await _engine.play();
      case 'pause':
        await _engine.pause();
      case 'playOrPause':
        await _engine.playOrPause();
      case 'seek':
        await _engine.seek(Duration(milliseconds: (a as num).toInt()));
      case 'rate':
        await _engine.setRate((a as num).toDouble());
      case 'volume':
        await _engine.setVolume((a as num).toDouble());
      case 'audio':
        await _engine.setAudioTrack(a as String?);
      case 'subtitles':
        await _engine.setSubtitleTrack(a as String?);
      case 'setOption':
        final l = a as List;
        await _engine.setOption('${l[0]}', '${l[1]}');
      case 'getOption':
        return _engine.getOption('$a');
      case 'command':
        await _engine.command([for (final x in a as List) '$x']);
      case 'screenshot':
        return _engine.screenshot();
      case 'focus':
        await _windowChannel.invokeMethod('focus');
      case 'bounds':
        // HomeTunes is closing the pop-out: where it is, for next time.
        return _bounds();
      case 'close':
        // Answered at once; the closing goes on after.
        unawaited(_close(tell: false));
    }
    return null;
  }

  void _action(String name) =>
      unawaited(popoutChannel.invokeMethod<void>('action', {'name': name}).catchError((_) {}));

  Future<List<Object?>?> _bounds() async {
    try {
      return await _windowChannel.invokeMethod<List<Object?>>('bounds');
    } catch (_) {
      return null;
    }
  }

  /// Back to HomeTunes ([back]) or just closing: the main window is told first (with where the
  /// window is, for next time), then the window goes.
  Future<void> _close({required bool tell, bool back = false}) async {
    if (_closing) return;
    _closing = true;
    final b = await _bounds();
    if (tell) {
      try {
        await popoutChannel.invokeMethod<void>('action', {'name': back ? 'back' : 'closed', 'bounds': b});
      } catch (_) {}
    }
    // The player goes before the window: the window's Flutter engine ends with it, and a player
    // still drawing into it then crashed HomeTunes (19 Dec).
    await _stopPlayer();
    try {
      await _windowChannel.invokeMethod('close');
    } catch (_) {}
  }

  bool _stopped = false;

  Future<void> _stopPlayer() async {
    if (_stopped) return;
    _stopped = true;
    _hide?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    try {
      await _player.stop();
      await _engine.dispose();
    } catch (_) {}
  }

  void _poke() {
    _hide?.cancel();
    if (!_shown && mounted) setState(() => _shown = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && _player.state.playing) setState(() => _shown = false);
    });
  }

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    _poke();
    if (k == LogicalKeyboardKey.space || k == LogicalKeyboardKey.keyK) {
      unawaited(_engine.playOrPause());
    } else if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.keyJ) {
      _action('back10');
    } else if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.keyL) {
      _action('forward10');
    } else if (k == LogicalKeyboardKey.keyM) {
      _mute();
    } else if (k == LogicalKeyboardKey.keyN) {
      _action('next');
    } else if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyI) {
      unawaited(_close(tell: true, back: true));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _mute() {
    final v = _player.state.volume;
    if (v > 0) {
      _volumeBeforeMute = v;
      unawaited(_engine.setVolume(0));
    } else {
      unawaited(_engine.setVolume(_volumeBeforeMute > 0 ? _volumeBeforeMute : 100));
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _focus.dispose();
    unawaited(_stopPlayer());
    super.dispose();
  }

  static String _time(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Focus(
            focusNode: _focus,
            autofocus: true,
            onKeyEvent: _key,
            child: MouseRegion(
              onHover: (_) => _poke(),
              onEnter: (_) => _poke(),
              child: Stack(fit: StackFit.expand, children: [
                Video(controller: _controller, controls: NoVideoControls, fill: Colors.black),
                // The picture: drag to move the window, double-click to go back to HomeTunes.
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) => unawaited(_windowChannel.invokeMethod('startDrag').catchError((_) {})),
                  onDoubleTap: () => unawaited(_close(tell: true, back: true)),
                  onTap: _poke,
                ),
                if (_ui['problem'] is String)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('${_ui['problem']}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                    ),
                  ),
                if (_ui['opening'] == true && _ui['problem'] == null)
                  const Center(child: SizedBox(width: 32, height: 32, child: CircularProgressIndicator())),
                IgnorePointer(
                  ignoring: !_shown,
                  child: AnimatedOpacity(
                    opacity: _shown ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: _controls(),
                  ),
                ),
                Positioned(right: 10, bottom: _shown ? 70 : 10, child: _corner()),
              ]),
            ),
          ),
        ),
      );

  Widget _controls() {
    final st = _player.state;
    final length = st.duration;
    final at = st.position > length ? length : st.position;
    Widget button(IconData icon, String tip, VoidCallback? onPressed, {double size = 22}) => IconButton(
          tooltip: tip,
          iconSize: size,
          visualDensity: VisualDensity.compact,
          color: Colors.white,
          onPressed: onPressed,
          icon: Icon(icon),
        );
    // The shading is only a picture: presses go through it to the picture underneath, so the
    // window can be dragged anywhere but the buttons and bars (19 Dec: the shading used to take
    // every press while the controls showed, so dragging never moved the window).
    return Stack(fit: StackFit.expand, children: [
      const IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xAA000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
              stops: [0, 0.25, 0.6, 1],
            ),
          ),
        ),
      ),
      Column(children: [
        Row(children: [
          const SizedBox(width: 10),
          Expanded(
            // (Words let presses through too: the title is a good place to drag the window by.)
            child: IgnorePointer(
              child: Text('${_ui['title'] ?? widget.start.title}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
            ),
          ),
          // Back into HomeTunes (19 Dec: an icon alone wasn't found; now it says so when there's room).
          if (View.of(context).physicalSize.width / View.of(context).devicePixelRatio >= 360)
            Tooltip(
              message: 'Back to HomeTunes (double-click or Esc)',
              child: TextButton.icon(
                key: const ValueKey('popout-back'),
                style: TextButton.styleFrom(foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                onPressed: () => _close(tell: true, back: true),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('Back to HomeTunes', style: TextStyle(fontSize: 12)),
              ),
            )
          else
            button(Icons.open_in_new, 'Back to HomeTunes (double-click or Esc)', () => _close(tell: true, back: true), size: 18),
          button(Icons.close, 'Stop and close', () => _close(tell: true), size: 20),
        ]),
        const Spacer(),
        SliderTheme(
          data: const SliderThemeData(trackHeight: 3, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6), overlayShape: RoundSliderOverlayShape(overlayRadius: 12)),
          child: Slider(
            key: const ValueKey('popout-bar'),
            value: length > Duration.zero ? at.inMilliseconds / length.inMilliseconds : 0,
            onChanged: length > Duration.zero
                ? (f) => unawaited(_engine.seek(Duration(milliseconds: (f * length.inMilliseconds).round())))
                : null,
          ),
        ),
        Row(children: [
          button(Icons.replay_10, 'Back', () => _action('back10')),
          button(st.playing ? Icons.pause : Icons.play_arrow, st.playing ? 'Pause' : 'Play', () => _engine.playOrPause(), size: 28),
          button(Icons.forward_10, 'Forward', () => _action('forward10')),
          if (_ui['hasNext'] == true) button(Icons.skip_next, 'Next', () => _action('next')),
          IgnorePointer(child: Text('${_time(at)} / ${_time(length)}', style: const TextStyle(color: Colors.white70, fontSize: 12))),
          const Spacer(),
          button(_ui['subtitlesOn'] == true ? Icons.subtitles : Icons.subtitles_off_outlined, 'Subtitles', () => _action('subtitles')),
          button(st.volume > 0 ? Icons.volume_up : Icons.volume_off, 'Mute (M)', _mute),
          SizedBox(
            width: 80,
            child: Slider(
              value: (st.volume / 100).clamp(0.0, 1.0),
              onChanged: (f) => unawaited(_engine.setVolume(f * 100)),
            ),
          ),
        ]),
      ]),
    ]);
  }

  /// Skip intro (filling up before an automatic skip), "Skipped intro · Undo", or Up next.
  Widget _corner() {
    final next = _ui['upNext'];
    if (next is Map) {
      return Material(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 4),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${next['heading']}', style: const TextStyle(color: Colors.white70, fontSize: 11)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text('${next['title']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
            Row(mainAxisSize: MainAxisSize.min, children: [
              TextButton(onPressed: () => _action('cancelUpNext'), child: Text('${next['cancel']}')),
              FilledButton(onPressed: () => _action('playUpNext'), child: Text('${next['play']}')),
            ]),
          ]),
        ),
      );
    }
    final skip = _ui['skip'];
    if (skip is String) {
      final fill = _ui['autoSkip'];
      return Material(
        color: Colors.black.withValues(alpha: 0.75),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6), side: const BorderSide(color: Colors.white70)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _action('skip'),
          child: Stack(children: [
            if (fill is num)
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: fill.toDouble().clamp(0.0, 1.0),
                  child: const ColoredBox(color: Colors.white24),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text(skip, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            ),
          ]),
        ),
      );
    }
    final skipped = _ui['skipped'];
    if (skipped is String) {
      return Material(
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.only(left: 12), child: Text(skipped, style: const TextStyle(color: Colors.white70))),
          TextButton(onPressed: () => _action('undo'), child: const Text('Undo')),
        ]),
      );
    }
    return const SizedBox.shrink();
  }
}

// The music video display on Now Playing (0.1.40).
//
// The song itself keeps playing in PlayerModel's engine, exactly as before (gapless, equaliser,
// ReplayGain, media keys all unchanged). This widget opens the song's video file in a second,
// muted player that decodes pictures only, and keeps it in step with the song:
//  * play / pause follow the song;
//  * the video's position is checked against the song's twice a second. Small drifts are caught
//    up by playing the (silent) video a little faster or slower ([videoSyncRate], 0.1.56), which
//    can't be seen; only when they're more than [videoSyncTolerance] apart (after a seek, a skip
//    back, repeat-one starting again) does the video jump. Before 0.1.56 every drift over 0.4 s
//    was a jump, and each jump froze the picture for a moment: on the phone that happened every
//    few seconds (the Playback log showed it), which was the music video stutter. 0.1.57: the
//    catch-up is quicker (up to 20 %), jumps only past 2 s, and a jump aims a little ahead of
//    the song by however long the last jumps took to land ([learnSeekLead]), because on the
//    phone a jump landed behind and soon needed another (still 4 jumps in 30 s in 0.1.56);
//  * the picture is drawn media_kit's usual way, never straight from the video chip (0.1.58,
//    see [musicVideoDrawing]);
//  * a new song with a video reuses the same player; the page shows the cover for songs without.
// Until the first picture arrives (or if the file can't be shown) the [fallback] (the cover) is
// shown instead, so there's never an empty black box.
// Buttons over the video (shown while the mouse is over it, or after a tap) make it bigger on
// Now Playing (Enlarge) or fill the screen (Full screen). In full screen the song's controls and
// title show over the video when the mouse moves; Esc, F or a double-click leave it.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' hide Track;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../services/engine/engines.dart';
import '../../services/video_drawing.dart';
import '../../services/video_stats.dart';
import '../../models/track.dart';
import '../../state/player_model.dart';
import '../theme.dart';
import 'always_on_top_button.dart';
import 'listening_controls.dart' show SkipIcon;
import 'lyrics_view.dart';
import 'player_controls.dart' show SeekBar, VolumeControl;
import 'turn_full_screen.dart';
import '../../state/settings/settings_groups.dart' as prefs;

/// How far the video may drift from the song before it jumps back into step (0.1.56: was 0.4 s;
/// smaller drifts are now caught up with [videoSyncRate]. 0.1.57: 2 s, was 1.5 s).
const videoSyncTolerance = Duration(milliseconds: 2000);

/// The most a jump aims ahead of the song to make up for the time the jump itself takes
/// (0.1.58: 2 s, was 4 s).
const maxSeekLead = Duration(seconds: 2);

/// Drift that's left alone: the two positions are only reported every so often, so smaller
/// differences are mostly noise.
const videoInStep = Duration(milliseconds: 100);

/// The video's speed to catch up a small drift: the song's speed when they're in step, else up
/// to 20 % faster (video behind) or slower (video ahead), aiming to close the gap in about
/// 2 seconds (0.1.57: was 10 % and 3 s, which couldn't keep up on the phone). The video is
/// silent, so the change can't be heard and is hard to see.
double videoSyncRate({required Duration song, required Duration video, double songSpeed = 1.0}) {
  final drift = video - song; // positive: the video is ahead
  if (drift.abs() <= videoInStep) return songSpeed;
  final adjust = (drift.inMilliseconds / 2000).clamp(-0.2, 0.2);
  return songSpeed * (1 - adjust);
}

/// Where the video should jump to, or null when it's close enough to the song already.
/// [videoLength] is null while the video's length isn't known yet. [lead] aims a little ahead
/// of the song (see [learnSeekLead]).
Duration? videoSeekTarget(
    {required Duration song, required Duration video, Duration? videoLength, Duration lead = Duration.zero}) {
  final known = videoLength != null && videoLength > Duration.zero;
  // A video shorter than the song (an intro cut off, say) just stays on its last picture.
  if (known && song >= videoLength) return null;
  if ((song - video).abs() <= videoSyncTolerance) return null;
  final target = song + lead;
  return known && target > videoLength ? videoLength : target;
}

/// The lead for the next jump (0.1.57). A jump takes time on a phone: the video decodes from
/// the nearest keyframe, which can be seconds back in a music video, and the song plays on
/// meanwhile, so the video landed behind and soon had to jump again (the Playback log showed
/// 4 jumps in 30 s). After each jump, however far the video still was behind the song ([song]
/// minus [video] once it settled) is added to the lead; if it overshot, the lead shrinks.
/// 0.1.58: a landing more than [videoSyncTolerance] out says the jump didn't work at all (the
/// video was stuck, or the song moved meanwhile), not how long a jump takes, so it's ignored.
Duration learnSeekLead(Duration lead, {required Duration song, required Duration video}) {
  final miss = song - video;
  if (miss.abs() > videoSyncTolerance) return lead;
  final next = lead + miss;
  if (next.isNegative) return Duration.zero;
  return next > maxSeekLead ? maxSeekLead : next;
}

/// Whether the video should keep playing in this app state. Only a window that can't be seen
/// (minimised, hidden, the phone app in the background) pauses it. A window that's merely not
/// the focused one is `inactive` on Windows but still visible, so the video carries on there.
/// (Pausing on `inactive` made the video stutter: the song played on, and the paused video was
/// jumped forward to it every 2 seconds.)
bool videoVisible(AppLifecycleState? state) =>
    state == null || state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

/// Shows [file] (a song's music video) muted and in step with the song that's playing.
class MusicVideoView extends StatefulWidget {
  /// The video file (LibraryModel.videoFileFor).
  final String file;

  /// Shown until the first picture arrives, or instead of the video if it can't be shown.
  final Widget fallback;

  /// Whether Now Playing shows the video enlarged, and the button that switches it (null: no
  /// Enlarge button).
  final bool enlarged;
  final VoidCallback? onToggleEnlarge;

  /// A small window (0.1.72): Now Playing is just the video, so the song's controls (title,
  /// progress bar, skips, previous / play / next, volume) go over the picture, as in full
  /// screen, with [onClose] (close Now Playing) at the top instead of "Leave full screen".
  final bool overlayControls;
  final VoidCallback? onClose;

  /// Whether the lyrics are on (a PC, 23 Dec 2026): full screen shows them over the picture, and the
  /// controls over it get a button for them. Null: neither.
  final ValueNotifier<bool>? lyrics;

  const MusicVideoView({
    super.key,
    required this.file,
    required this.fallback,
    this.enlarged = false,
    this.onToggleEnlarge,
    this.overlayControls = false,
    this.onClose,
    this.lyrics,
  });

  @override
  State<MusicVideoView> createState() => _MusicVideoViewState();
}

class _MusicVideoViewState extends State<MusicVideoView> with WidgetsBindingObserver {
  // The video's own player: muted, no sound decoded, no subtitles.
  final Player _video = createEngine(EngineUse.musicVideo);
  // Always media_kit's own drawing (0.1.58). 0.1.57 drew music videos straight from the video
  // chip too, but this player has no sound, and without sound to keep time by that way of
  // drawing let the video freeze and then race ahead (the Playback log showed it 18.7 s behind,
  // then 55.5 s ahead). The usual way only dropped 1 picture a minute here anyway.
  late final VideoController _controller = VideoController(_video, configuration: musicVideoDrawing);
  // Playback stats in the Playback log (0.1.55). Null in tests.
  late final VideoStats? _stats = VideoStats.forPlayer(_video, 'Music video');
  // Reaches the Video widget to go full screen.
  final GlobalKey<VideoState> _videoKey = GlobalKey<VideoState>();
  // Turning the phone sideways goes full screen, and upright comes back (23 Dec 2026).
  final TurnFullScreen _turn = TurnFullScreen();
  prefs.VideoSettings? _videoSettings; // for turning the phone
  late final PlayerModel _song;
  final List<StreamSubscription> _subs = [];

  /// True once the video has a picture size (its first frame is ready).
  bool _ready = false;

  /// The file couldn't be opened or has no pictures: the cover stays.
  bool _failed = false;

  // Seeking a video takes a moment (it decodes from the nearest keyframe), so after a seek the
  // video isn't checked again for a little while, or it would keep chasing the song.
  DateTime _nextCheck = DateTime.fromMillisecondsSinceEpoch(0);
  // The app can be seen (the video pauses while it can't, to save battery). See [videoVisible].
  bool _onScreen = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _song = context.read<PlayerModel>();
    _videoSettings = Provider.of<prefs.VideoSettings?>(context, listen: false);
    _onScreen = videoVisible(WidgetsBinding.instance.lifecycleState);
    _setUp();
  }

  Future<void> _setUp() async {
    try {
      // The song plays in the main player; this one never makes a sound.
      await prepareEngine(_video, EngineUse.musicVideo);
    } catch (_) {}
    if (!mounted) return; // closed meanwhile (0.2.30: the listeners below were left behind)
    await _video.setVolume(0);
    if (!mounted) return;
    _subs.addAll([
      _video.stream.width.listen((w) {
        final ready = (w ?? 0) > 0;
        if (ready != _ready && mounted) setState(() => _ready = ready);
      }),
      // The shape can change when the height arrives after the width: redraw to fit it.
      _video.stream.height.listen((_) {
        if (_ready && mounted) setState(() {});
      }),
      _video.stream.error.listen((_) {
        // Only give up if nothing has been shown yet; a hiccup mid-video isn't worth hiding it.
        if (!_ready && mounted) setState(() => _failed = true);
      }),
      _song.positionStream.listen((_) => _keepInStep()),
      _video.stream.playing.listen((p) => _stats?.playing(p)),
      _video.stream.buffering.listen((b) => _stats?.buffering(b)),
    ]);
    _song.addListener(_followPlayPause);
    await _open(widget.file);
  }

  Future<void> _open(String file) async {
    if (!mounted) return;
    setState(() {
      _ready = false;
      _failed = false;
    });
    _nextCheck = DateTime.now().add(const Duration(seconds: 1));
    try {
      final at = _song.position;
      _stats?.started(_song.current?.title ?? p.basenameWithoutExtension(file));
      _setRate(_song.speed, force: true); // a new file starts at the song's own speed
      await _video.open(Media(file, start: at > Duration.zero ? at : null), play: _shouldPlay);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  bool get _shouldPlay => _song.playing && _onScreen;

  /// Play and pause with the song.
  void _followPlayPause() {
    if (_failed) return;
    if (_shouldPlay != _video.state.playing) {
      _shouldPlay ? _video.play() : _video.pause();
      // Starting again: line up with the song straight away.
      _nextCheck = DateTime.fromMillisecondsSinceEpoch(0);
    }
  }

  /// Called on each tick of the song's position: moves the video if it has drifted.
  void _keepInStep() {
    if (_failed || !_ready) return;
    final now = DateTime.now();
    if (now.isBefore(_nextCheck)) return;
    _nextCheck = now.add(const Duration(milliseconds: 500));
    _followPlayPause();
    // Out of sight the video is paused on purpose: don't drag it along behind the song.
    // It's lined up again as soon as the window can be seen (didChangeAppLifecycleState).
    if (!_onScreen) return;
    // Still settling after a jump: wait for it (up to 3 s) rather than measuring a half-finished
    // seek.
    if (_video.state.buffering && now.isBefore(_settleUntil)) return;
    final song = _song.position, video = _video.state.position, length = _video.state.duration;
    // The first look after a jump: learn how far behind (or ahead) it landed (0.1.57).
    if (_justJumped) {
      _justJumped = false;
      _seekLead = learnSeekLead(_seekLead, song: song, video: video);
    }
    final target = videoSeekTarget(song: song, video: video, videoLength: length, lead: _seekLead);
    if (target != null) {
      // Far apart (the song was moved, or the video was paused out of sight): jump.
      _nextCheck = now.add(const Duration(seconds: 2));
      _settleUntil = now.add(const Duration(seconds: 3));
      _stats?.jumped(video - song);
      _justJumped = true;
      _setRate(_song.speed);
      _video.seek(target);
      return;
    }
    // Past the end of a shorter video: it stays on its last picture.
    if (length > Duration.zero && song >= length) return;
    // Close: nudge the video's speed so it catches up without a visible jump (0.1.56).
    _setRate(videoSyncRate(song: song, video: video, songSpeed: _song.speed));
  }

  // The video's speed now (1.0 unless catching up), and until when a jump is still settling.
  double _rate = 1.0;
  DateTime _settleUntil = DateTime.fromMillisecondsSinceEpoch(0);
  // How far ahead of the song a jump aims, learnt from how the last jumps landed (0.1.57,
  // [learnSeekLead]); kept for the next songs, as it depends on the device more than the file.
  Duration _seekLead = Duration.zero;
  bool _justJumped = false;

  /// Changes the video's speed, skipping tiny changes (each one is a call into the engine), but
  /// always going back exactly to the song's speed once in step.
  void _setRate(double r, {bool force = false}) {
    if (!force && r == _rate) return;
    if (!force && (r - _rate).abs() < 0.01 && r != _song.speed) return;
    _rate = r;
    _video.setRate(r);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = videoVisible(state);
    if (visible == _onScreen) return;
    _onScreen = visible;
    _followPlayPause();
    // Back in sight: line up with the song straight away.
    if (visible) _nextCheck = DateTime.fromMillisecondsSinceEpoch(0);
  }

  @override
  void didUpdateWidget(MusicVideoView old) {
    super.didUpdateWidget(old);
    // The next song has a video too: reuse this player.
    if (old.file != widget.file) _open(widget.file);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _song.removeListener(_followPlayPause);
    for (final s in _subs) {
      s.cancel();
    }
    _stats?.dispose();
    // Still full screen (e.g. the next song has no video): leave it first, and let the
    // full-screen page go before its player does.
    final state = _videoKey.currentState;
    if (state != null && state.isFullscreen()) {
      state.exitFullscreen();
      Future<void>.delayed(const Duration(milliseconds: 500), _video.dispose);
    } else {
      _video.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The video is drawn (invisibly) even before its first picture, so it can start.
    return Stack(alignment: Alignment.center, children: [
      if (!_failed)
        Offstage(
          offstage: !_ready,
          child: LayoutBuilder(builder: (context, box) {
            // As big as fits, keeping the video's own shape (16:9 until it's known).
            final w = _video.state.width, h = _video.state.height;
            final ratio = (w != null && h != null && w > 0 && h > 0) ? w / h : 16 / 9;
            var width = box.maxWidth;
            var height = width / ratio;
            if (height > box.maxHeight) {
              height = box.maxHeight;
              width = height * ratio;
            }
            return ClipRRect(
              borderRadius: AppShape.circular(8),
              child: SizedBox(
                width: width,
                height: height,
                child: Video(
                  key: _videoKey,
                  controller: _controller,
                  controls: (state) => TurnFullScreenWatcher(
                    turn: _turn,
                    on: () => _videoSettings?.videoTurnFullScreen ?? true,
                    playing: () =>
                        (_video.state.playing || !(_videoSettings?.videoTurnOnlyPlaying ?? true)) &&
                        (_video.state.width ?? 0) > 0,
                    changes: [_video.stream.playing, _video.stream.width],
                    child: MusicVideoControls(
                      enlarged: widget.enlarged,
                      onToggleEnlarge: widget.onToggleEnlarge,
                      overlay: widget.overlayControls,
                      onClose: widget.onClose,
                      lyrics: widget.lyrics,
                    ),
                  ),
                  fill: Colors.black,
                  onEnterFullscreen: _turn.onEnter,
                  onExitFullscreen: _turn.onExit,
                  // The video plays and pauses with the song; see didChangeAppLifecycleState.
                  pauseUponEnteringBackgroundMode: false,
                ),
              ),
            );
          }),
        ),
      if (_failed || !_ready) widget.fallback,
    ]);
  }
}

/// The buttons over a music video. On Now Playing: Enlarge / Shrink and Full screen, in the
/// bottom corner. In full screen: the song's title, a progress bar with the times, skip back /
/// forward, previous / play-pause / next, the volume (wide screens) and a button to leave full
/// screen (0.1.59: like a normal video's full screen; before, just the title and three buttons).
/// Both fade in when the mouse moves (or on a touch, which also keeps them up while dragging the
/// progress bar) and out after 3 seconds. Keys in full screen: Esc or F leaves, Space plays or
/// pauses the song, ← → skip by Settings › Videos' amounts (0.1.59). Double-click switches full
/// screen on and off.
class MusicVideoControls extends StatefulWidget {
  final bool enlarged;
  final VoidCallback? onToggleEnlarge;

  /// The song's controls over the picture inside the page (a small window, 0.1.72), as in full
  /// screen; [onClose] closes Now Playing.
  final bool overlay;
  final VoidCallback? onClose;

  /// See [MusicVideoView.lyrics].
  final ValueNotifier<bool>? lyrics;
  const MusicVideoControls(
      {super.key, this.enlarged = false, this.onToggleEnlarge, this.overlay = false, this.onClose, this.lyrics});

  @override
  State<MusicVideoControls> createState() => _MusicVideoControlsState();
}

class _MusicVideoControlsState extends State<MusicVideoControls> {
  bool _visible = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _poke();
  }

  /// Shows the buttons and hides them again after a few seconds of no movement.
  void _poke() {
    _hide?.cancel();
    if (!_visible) setState(() => _visible = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || !isFullscreen(context)) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape || e.logicalKey == LogicalKeyboardKey.keyF) {
      exitFullscreen(context);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.space) {
      context.read<PlayerModel>().togglePlay();
      _poke();
      return KeyEventResult.handled;
    }
    // ← → skip, as on a normal video (0.1.59).
    final back = e.logicalKey == LogicalKeyboardKey.arrowLeft, ahead = e.logicalKey == LogicalKeyboardKey.arrowRight;
    if (back || ahead) {
      final video = Provider.of<prefs.VideoSettings?>(context, listen: false);
      final secs = back ? (video?.videoSkipBackSeconds ?? 10) : (video?.videoSkipForwardSeconds ?? 10);
      context.read<PlayerModel>().skipBy(Duration(seconds: back ? -secs : secs));
      _poke();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final full = isFullscreen(context);
    return Focus(
      autofocus: full,
      onKeyEvent: _onKey,
      child: MouseRegion(
        onHover: (_) => _poke(),
        cursor: _visible || !full ? MouseCursor.defer : SystemMouseCursors.none,
        child: _withLyrics(full, GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _poke,
          onDoubleTap: () => toggleFullscreen(context),
          child: Stack(children: [
            const Positioned.fill(child: SizedBox.expand()),
            Positioned.fill(
              child: IgnorePointer(
                ignoring: !_visible,
                child: AnimatedOpacity(
                  opacity: _visible ? 1 : 0,
                  duration: const Duration(milliseconds: 200),
                  // A touch or drag on the buttons keeps them up (dragging the progress bar or
                  // the volume on a phone isn't a tap, 0.1.59).
                  child: Listener(
                    onPointerDown: (_) => _poke(),
                    onPointerMove: (_) => _poke(),
                    child: full
                        ? _FullScreenBar(lyrics: widget.lyrics)
                        : widget.overlay
                            ? _FullScreenBar(inPage: true, onClose: widget.onClose, lyrics: widget.lyrics)
                            : _cornerButtons(context),
                  ),
                ),
              ),
            ),
          ]),
        )),
      ),
    );
  }

  /// Full screen on a PC: the lyrics at the right, over the picture, when they're on. Beside the
  /// [controls] rather than in them, so clicking a line isn't taken for the start of a double-click.
  Widget _withLyrics(bool full, Widget controls) {
    final on = widget.lyrics;
    if (on == null || !full) return controls;
    return ValueListenableBuilder<bool>(
      valueListenable: on,
      builder: (context, show, _) {
        final track = context.select<PlayerModel, Track?>((p) => p.current);
        final width = MediaQuery.sizeOf(context).width;
        return Stack(children: [
          Positioned.fill(child: controls),
          if (show && track != null)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 200),
              top: 76, // under the pin
              right: 24,
              bottom: _visible ? 190 : 32, // over the bar while it's there
              width: (width * 0.36).clamp(280.0, 620.0),
              child: Material(
                key: const ValueKey('music-video-lyrics'),
                color: AppColors.surface.withValues(alpha: 0.75), // the theme's, as the words are
                borderRadius: AppShape.circular(12),
                clipBehavior: Clip.antiAlias,
                child: LyricsView(key: ValueKey(track.id), track: track),
              ),
            ),
        ]);
      },
    );
  }

  Widget _cornerButtons(BuildContext context) => Align(
        alignment: Alignment.bottomRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (widget.onToggleEnlarge != null)
              _RoundButton(
                icon: widget.enlarged ? Icons.close_fullscreen : Icons.open_in_full,
                tooltip: widget.enlarged ? 'Make the video smaller' : 'Enlarge the video',
                onPressed: widget.onToggleEnlarge!,
              ),
            const SizedBox(width: 8),
            _RoundButton(icon: Icons.fullscreen, tooltip: 'Full screen', onPressed: () => enterFullscreen(context)),
          ]),
        ),
      );
}

/// Full screen: the song's title and controls along the bottom, and a way out. [inPage] (0.1.72):
/// the same over the video on Now Playing in a small window, with Close (Now Playing) at the top
/// and Full screen in the corner.
class _FullScreenBar extends StatelessWidget {
  const _FullScreenBar({this.inPage = false, this.onClose, this.lyrics});
  final bool inPage;
  final ValueNotifier<bool>? lyrics;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PlayerModel>();
    final t = p.current;
    return LayoutBuilder(builder: (context, area) {
    // A small picture (sharing a small window with the lyrics): the title keeps clear of Close.
    final small = inPage && area.maxHeight < 250;
    return Stack(children: [
      Positioned(
        left: 16,
        top: 16,
        child: inPage
            ? _RoundButton(
                key: const ValueKey('music-video-close'),
                icon: Icons.keyboard_arrow_down,
                tooltip: 'Close',
                onPressed: onClose ?? () => Navigator.of(context).maybePop())
            : _RoundButton(
                icon: Icons.fullscreen_exit, tooltip: 'Leave full screen (Esc)', onPressed: () => exitFullscreen(context)),
      ),
      // The "Always on top" pin (0.1.60, the PC only).
      const Positioned(right: 16, top: 16, child: AlwaysOnTopButton(round: true)),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          decoration: const BoxDecoration(
            gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black87]),
          ),
          // 0.1.59: like a normal video's full screen: the title, a progress bar with the
          // times, skip back / forward (Settings › Videos' amounts), previous / play-pause /
          // next, and the volume (on wider screens; a phone has its own volume buttons).
          child: LayoutBuilder(builder: (context, box) {
            final wide = box.maxWidth >= 640;
            final video = Provider.of<prefs.VideoSettings?>(context);
            final back = video?.videoSkipBackSeconds ?? 10, ahead = video?.videoSkipForwardSeconds ?? 10;
            Widget button(String tip, Widget icon, VoidCallback onPressed, {double size = 32, Key? key}) =>
                IconButton(key: key, tooltip: tip, iconSize: size, color: Colors.white, icon: icon, onPressed: onPressed);
            final controls = Row(mainAxisSize: MainAxisSize.min, children: [
              button('Back $back seconds', SkipIcon(seconds: back, forward: false, size: 28, color: Colors.white),
                  () => p.skipBy(-Duration(seconds: back)), key: const ValueKey('music-video-skip-back')),
              button('Previous', const Icon(Icons.skip_previous), () => p.previous()),
              button(p.playing ? 'Pause' : 'Play', Icon(p.playing ? Icons.pause_circle_filled : Icons.play_circle_filled),
                  p.togglePlay, size: 48),
              button('Next', const Icon(Icons.skip_next), p.next),
              button('Forward $ahead seconds', SkipIcon(seconds: ahead, forward: true, size: 28, color: Colors.white),
                  () => p.skipBy(Duration(seconds: ahead)), key: const ValueKey('music-video-skip-forward')),
            ]);
            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: EdgeInsets.only(left: small ? 48 : 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t?.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white, fontSize: small ? 17 : 22, fontWeight: FontWeight.w800)),
                  Text(t?.artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white70, fontSize: small ? 13 : 16)),
                ]),
              ),
              const SizedBox(height: 4),
              const SeekBar(key: ValueKey('music-video-seek'), compact: true, timeColor: Colors.white70),
              Row(children: [
                Expanded(
                  child: Align(
                    alignment: wide ? Alignment.centerLeft : Alignment.center,
                    child: FittedBox(fit: BoxFit.scaleDown, child: controls),
                  ),
                ),
                if (wide) const VolumeControl(key: ValueKey('music-video-volume'), sliderWidth: 110),
                const SizedBox(width: 8),
                if (lyrics case final on?) ...[
                  ValueListenableBuilder<bool>(
                    valueListenable: on,
                    builder: (context, show, _) => _RoundButton(
                      key: const ValueKey('music-video-lyrics-button'),
                      icon: Icons.lyrics_outlined,
                      tooltip: show ? 'Hide lyrics' : 'Lyrics',
                      on: show,
                      onPressed: () => on.value = !show,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                inPage
                    ? _RoundButton(icon: Icons.fullscreen, tooltip: 'Full screen', onPressed: () => enterFullscreen(context))
                    : _RoundButton(
                        icon: Icons.fullscreen_exit, tooltip: 'Leave full screen', onPressed: () => exitFullscreen(context)),
              ]),
            ]);
          }),
        ),
      ),
    ]);
    });
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool on;
  const _RoundButton({super.key, required this.icon, required this.tooltip, required this.onPressed, this.on = false});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black54,
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tooltip,
          icon: Icon(icon, color: on ? Theme.of(context).colorScheme.primary : Colors.white),
          onPressed: onPressed,
        ),
      );
}

// One open video page's playback (refactor phase 5, 9 Oct 2026). Everything the video page used
// to run itself, moved here unchanged so the page only draws: opening a video (carrying on from
// its place, rewinding a little after a break, the collection's speed), previous / next in the
// collection, Up next after the end, the audio and subtitle choice remembered per collection,
// saving the place, the videos' equaliser, the volume boost's top, pausing the music (and being
// paused by it), and the bottom bar / media keys (NowWatching). The player is a [VideoEngine]
// (services/engine/video_engine.dart): media_kit in the app, a fake in tests.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/eq_preset.dart' show EqPreset;
import '../models/video_item.dart';
import '../models/video_segments.dart';
import '../models/volume_boost.dart';
import '../services/engine/audio_chain.dart';
import '../services/engine/engines.dart' show VideoBuffer;
import '../services/engine/video_engine.dart';
import '../services/path_safety.dart';
import '../services/playback_log.dart';
import '../services/preview_sheets.dart' show PreviewSheets;
import '../services/subsonic_client.dart' show hideSecrets;
import '../services/video_drawing.dart' show VideoDrawing;
import '../services/video_names.dart';
import '../services/video_stats.dart';
import 'equalizer_model.dart';
import 'library_model.dart';
import 'now_watching.dart';
import 'player_model.dart';
import 'remote_videos.dart';
import 'server_videos.dart' show serverSubtitleInfo, isPictureSubtitleCodec;
import 'settings/settings_groups.dart' show PlaybackSettings, SkipMode, VideoSettings;
import 'settings/type_languages.dart';
import 'video_filters.dart';
import 'video_library_model.dart';
import 'video_shuffle.dart';
import 'video_tracks.dart';
import 'video_types.dart' show videoType;

export '../services/video_drawing.dart' show VideoDrawing;

/// What the video player sends the engine for [preset]: the equaliser filter (bands at or above
/// half of [sampleRate] left out, as for music) and the overall level in dB (mpv's
/// `replaygain-fallback`). Refactor phase 1, 8 Oct 2026; since phase 4 worked out by the
/// shared [AudioChain]; since phase 7 here (it was in video_player_screen.dart, which still
/// exports it).
({String filter, String level}) videoEqualizerSettings(EqPreset? preset, {int? sampleRate}) =>
    AudioChain.settingsFor(preset, sampleRate: sampleRate);

/// Picture formats that the video chips in TVs and phones don't play properly from old AVI files
/// (0.2.8). The user (2 Nov 2026): Disney films "don't seem to play properly. Some play audio but
/// are black screens, some don't load anything and others freeze on a fixed frame", though VLC
/// plays them. On the test TV: DivX 3 (msmpeg4v3) has no chip decoder at all (decoded in
/// software, then nowhere to draw it: sound, black screen); XviD / DivX 5 (mpeg4) with B-frames
/// goes to the chip, whose pictures come back out of order (AVI keeps no display times), so the
/// clock jumps about and nothing shows, or it freezes. Software decoding plays them all, as VLC
/// does; at their sizes (mostly about 640×360) that's light work.
const oldVideoFormats = {
  'mpeg4', 'msmpeg4', 'msmpeg4v1', 'msmpeg4v2', 'msmpeg4v3', 'divx', 'xvid', 'dx50', 'div3', //
  'h263', 'flv1', 'wmv1', 'wmv2', 'wmv3', 'rv10', 'rv20', 'rv30', 'rv40', 'vp6', 'vp6f', 'theora',
};

/// Whether [codec] (a server's name for the picture's format) is one of [oldVideoFormats].
bool isOldVideoFormat(String? codec) => codec != null && oldVideoFormats.contains(codec.trim().toLowerCase());

class VideoSession extends ChangeNotifier {
  VideoSession({
    required this.engine,
    required this.videos,
    required this.music,
    required String videoId,
    this.watching,
    this.equalizer,
    this.stats,
    this.onReady,
    this.onCarryOn,
    this.shuffle,
    VoidCallback? onOpenPage,
    this.upNextTick = const Duration(seconds: 1),
    this.tracksSettle = const Duration(milliseconds: 200),
    this.openingTimeout = const Duration(seconds: 12),
    this.stallLimit = const Duration(seconds: 15),
    this.drawing = VideoDrawing.none,
    this.onNeedAppDrawing,
    this.seeksTracked = false,
  })  : _id = videoId,
        shownId = ValueNotifier(videoId) {
    transport = VideoEngineTransport(engine, maxVolume: () => _playback.maxVolume);
    music.addListener(_onMusicChanged);
    // The bottom bar and the system media controls show and control this video (30 Sep).
    watching?.attach(transport, onOpen: onOpenPage);
    equalizer?.addListener(_applyEqualizer);
    // Volume boost (0.1.62): the volume can go above 100 up to Settings › Playback's top.
    _playback.addListener(_followVolumeTop);
    if (engine.hasOptions) engine.setOption('volume-max', '$engineVolumeMax');
    // Subtitle size (0.2.8): the PC's engine draws subtitles itself (Android's are the app's).
    _video.addListener(_applySubtitleSize);
    _applySubtitleSize();
    _subs.addAll([
      engine.completedStream.listen((done) {
        if (done && _fileOpen) _finished();
      }),
      engine.errorStream.listen((e) {
        // What the player said, in the Playback log (0.2.7: The Lion King's .avi wouldn't play on
        // the TV and nothing said why).
        final v = videos.byId(_id);
        PlaybackLog.add('Video${v == null ? '' : ' "${v.title}"'}${_address?.converted ?? false ? ' (converted copy)' : ''}: '
            'the player said "${hideSecrets(e.toString())}"');
        // A server video that won't play as it is (0.2.1): ask the server for a converted copy,
        // once, before saying it can't be played.
        // (0.2.7) Also when it knows its length but hasn't started moving: The Lion King's .avi
        // opened part-way in, said "Error decoding audio." and stood still on one picture.
        final address = _address;
        final why = 'the player said "${hideSecrets(e.toString())}"';
        // (0.2.8) The converted copy, else (drawn from the chip) the app decoding it: [_fallBack].
        if (!_disposed && (engine.duration == Duration.zero || !_moving) && address != null && _fallBack(why)) return;
        if (!_disposed && engine.duration == Duration.zero) {
          problem = 'Can\'t play this video: $e';
          notifyListeners();
          shown();
        }
      }),
      // Playing and moving on: it's showing (some files never report a first picture).
      engine.positionStream.listen((at) {
        if (!_fileOpen) return; // still the last video's (0.2.30)
        stats?.moved(at); // 0.1.58: skips are noted in the Playback log
        // Moving: more than a second of playing on, counted in small steps forward (0.2.7). A jump
        // (the resume place, then 0:00 when the file couldn't go there) isn't playing: The Lion
        // King's .avi said 40:08, then stood at 0:00 on one picture.
        if (!_moving) {
          final last = _lastAt;
          _lastAt = at;
          if (last != null) {
            final step = at - last;
            if (step > Duration.zero && step <= const Duration(seconds: 3)) {
              _played += step;
              if (_played > const Duration(seconds: 1)) {
                _moving = true;
                // (0.2.8) It plays after all (mpv found another way after "Could not open
                // codec."): the message goes.
                if (problem != null) {
                  problem = null;
                  notifyListeners();
                }
                // (0.2.8) Moving, so sound is playing: is the chip really decoding the picture?
                if (drawing == VideoDrawing.chip && !_chipChecked) {
                  _chipChecked = true;
                  final id = _id;
                  Timer(const Duration(seconds: 1), () => _checkChip(id));
                }
              }
            }
          }
        } else {
          _watchClock(at);
        }
        if (opening && at > Duration.zero && engine.isPlaying) shown();
        _followSegments(at);
      }),
      engine.playingStream.listen((playing) {
        // One thing at a time: whenever the video starts (or carries on), the music or
        // audiobook pauses (30 Sep: before, only when the page first opened).
        if (playing && music.playing) music.pause();
        if (!playing) savePlace();
        stats?.playing(playing);
      }),
      engine.bufferingStream.listen((b) => stats?.buffering(b)),
      engine.sampleRateStream.listen(_chain.sampleRateChanged),
      engine.tracksStream.listen((_) => _setUpTracks()),
      engine.trackStream.listen((_) => _readCurrentTracks()),
    ]);
    // Quietly (0.2.8): only the place, nothing else redrawn, so the picture doesn't stall.
    _saveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (engine.isPlaying) savePlace(quiet: true);
    });
    open(_id);
  }

  final VideoEngine engine;
  final VideoLibraryModel videos;
  final PlayerModel music;

  /// What the bottom bar and media keys use to reach this player. Null in tests without one.
  final NowWatching? watching;

  /// The equaliser (Settings › Videos can give videos their own preset). Null in tests without one.
  final EqualizerModel? equalizer;

  /// Playback stats in the Playback log (0.1.55): decoding, dropped pictures, waits. Null in tests.
  final VideoStats? stats;

  /// Called once, when the first video is showing (or can't be played): the loading page fades.
  final VoidCallback? onReady;

  /// A video opened part-way through, at this place: the page offers Start over.
  final void Function(Duration from)? onCarryOn;

  /// How fast Up next counts down, how long added subtitle files get to show up, and the longest
  /// the opening spinner stays up (shorter in tests).
  final Duration upNextTick, tracksSettle, openingTimeout;

  late final VideoEngineTransport transport;

  /// Playing a collection shuffled (0.2.6): next / previous and Up next follow this order
  /// instead of the collection's, and it stops at the end. Null: the collection's own order.
  VideoShuffle? shuffle;

  /// Stops shuffling: from the video playing now, it plays on in the collection's own order.
  void stopShuffle() {
    if (shuffle == null) return;
    shuffle = null;
    _showInBar();
    notifyListeners();
  }

  LibraryModel get settings => videos.library;
  PlaybackSettings get _playback => videos.library.settings.playback;
  VideoSettings get _video => videos.library.settings.video;

  // Sends the videos' preset to this player (services/engine/audio_chain.dart, shared with the
  // music player): the bands as a filter, with those at or above half the sound's sample rate
  // left out (refactor phase 1), and the overall level as mpv's `replaygain-fallback` (the gain
  // used for files without ReplayGain tags, as videos are), so the volume slider stays the
  // listener's. A volume filter in the lavfi graph stalled playback on this engine
  // (tool/bench/frame_picker_engine_test.dart).
  late final AudioChain _chain = AudioChain(
    preset: () => equalizer?.activeForVideos,
    hasOptions: () => engine.hasOptions,
    setOption: engine.setOption,
    level: EqLevel.replayGainFallback,
    name: 'video player',
  );

  /// The engine has the video called [id] (0.2.30). While the next one is being opened the last one
  /// may still be playing: its place, its credits and its end were taken for the new one's, which
  /// then showed as watched or began in the wrong place.
  bool _fileOpen = false;

  final List<StreamSubscription> _subs = [];
  Timer? _saveTimer, _upNextTimer, _openingTimer;
  bool _disposed = false;

  /// The video playing now (the page moves on to the next one in its collection).
  String get id => _id;
  String _id;

  /// The video on screen, for the previous / next buttons (0.1.71). They listen to this rather
  /// than being built with a fixed target: full screen keeps the controls it was opened with, so
  /// a target worked out then went stale after one press, and the next press replayed the video
  /// now playing.
  final ValueNotifier<String> shownId;

  /// The speed now (starts at the collection's own, else Settings › Videos' usual one).
  double speed = 1.0;

  /// The file couldn't be found or opened.
  String? problem;

  // Tracks: set up once per file, when the engine first lists them.
  bool tracksSetUp = false;
  String aid = 'auto', sid = 'auto';

  // Playing on: the next video and the seconds left before it starts.
  VideoItem? upNext;
  int countdown = 0;

  // ---- intros, recaps and credits (19 Dec 2026, Part 9) ----

  /// The video's intros, recaps, credits and previews (state/video_segments.dart); none until read.
  List<VideoSegment> segments = const [];

  /// The intro or recap playing now, offering its Skip button (null: none).
  VideoSegment? skippable;

  /// With Skip automatically: 0 to 1 as the button fills before it skips; null when not counting.
  double? autoSkip;

  /// Just skipped: what, and where it was, for Undo (cleared after a few seconds).
  ({VideoSegment segment, Duration from})? skipped;

  /// The Up next card came as the credits started (Next episode / Watch credits). Its [countdown]
  /// is 0 when it doesn't play on by itself (a scene after the credits, or the setting is off).
  bool upNextAtCredits = false;

  int _opened = 0;
  bool _creditsDone = false;
  final Set<VideoSegment> _noAuto = {};
  Timer? _autoTimer, _skippedTimer;

  /// Opening (0.1.42): a video is being opened and isn't showing yet. The first time, the loading
  /// page covers the whole page; for the next / previous video a spinner shows on the picture.
  bool opening = false;

  /// The first video has shown, and [onReady] was called.
  bool get toldReady => _toldReady;
  bool _toldReady = false;

  /// The video is showing (or can't be played): stop the spinner and lift the loading page.
  void shown() {
    _openingTimer?.cancel();
    if (_disposed) return;
    if (opening) {
      opening = false;
      notifyListeners();
    }
    if (!_toldReady) {
      _toldReady = true;
      // Not straight away: this can happen while the page is first being built.
      final ready = onReady;
      if (ready != null) Future.microtask(ready);
    }
  }

  /// The previous / next video buttons: keep this one's place, then open that one.
  void goTo(String id) {
    if (_disposed || id == _id) return;
    savePlace();
    open(id);
  }

  /// The video before / after [id] in its collection (or in the [shuffle]), or null at either end.
  VideoItem? neighbour(String id, {required bool forward}) {
    final v = videos.byId(id);
    if (v == null) return null;
    final s = shuffle;
    if (s != null && s.contains(id)) {
      // Videos gone since the shuffle started (a rescan) are passed over.
      for (var at = id;;) {
        final n = forward ? s.after(at) : s.before(at);
        if (n == null) return null;
        final found = videos.byId(n);
        if (found != null) return found;
        at = n;
      }
    }
    return forward ? videos.after(v) : videos.before(v);
  }

  /// Previous / next video, worked out when pressed from the video playing now (0.1.71).
  void jump({required bool forward}) {
    final target = neighbour(_id, forward: forward);
    if (target != null) goTo(target.id);
  }

  /// The file (or server address) of the video on the page now, or null if it can't be found.
  /// For the seek preview (0.1.84), which opens the same video in a hidden player.
  String? get file => _file;
  String? _file;

  /// The video's timeline preview sheets made ahead of time on the PC, or null (10 Dec 2026).
  PreviewSheets? get previewSheets => _previewSheets;
  PreviewSheets? _previewSheets;

  /// Where the video on the page now is playing from (a file, or a server address; 0.2.1).
  VideoAddress? get address => _address;
  VideoAddress? _address;

  /// The server video last told it had started, so it can be told it stopped.
  String? _reportedId;

  /// A server video that wouldn't play as it is was reopened as a converted copy (0.2.1).
  bool _triedConverted = false;

  /// Where the video first said it was after opening, and whether it has moved on since (0.2.7).
  Duration? _lastAt;
  Duration _played = Duration.zero;
  bool _moving = false;
  Timer? _stallTimer;

  /// How long a server video gets to start moving before a converted copy is asked for instead.
  final Duration stallLimit;

  void _applySubtitleSize() {
    if (!_disposed && engine.hasOptions) engine.setOption('sub-scale', '${_video.subtitleSize}');
  }

  /// How the page shows the picture (0.2.8), and how to ask it to start again with the app
  /// drawing the picture, at video [id] (the page makes a new player; this session closes).
  final VideoDrawing drawing;
  final void Function(String id)? onNeedAppDrawing;

  /// Every seek goes through [VideoEngine.seek] (the TV's controls), so a jump in the clock soon
  /// after none is the file's own (0.2.8). A phone's player controls seek the player directly, so
  /// there the clock isn't watched.
  final bool seeksTracked;

  /// Videos found this time HomeTunes is open to need software decoding (the chip couldn't show
  /// them), so they go straight there when opened again (0.2.8).
  static final Set<String> _needsSoftware = {};

  /// For tests: forgets [_needsSoftware].
  @visibleForTesting
  static void forgetSoftwareFinds() => _needsSoftware.clear();

  /// Whether the video on the page now is decoded in software (0.2.8).
  bool get software => _software;
  bool _software = false;

  bool _chipChecked = false, _handedOver = false;
  Duration? _openedAt, _prevAt;
  final List<DateTime> _selfJumps = [];

  /// Drawn straight from the chip, and the page can start again with the app drawing (0.2.8).
  bool get _chipMayBeTheProblem =>
      drawing == VideoDrawing.chip && onNeedAppDrawing != null && !(_address?.converted ?? false) && !_handedOver;

  /// The chip can't show this video: the page starts again with the app drawing the picture and
  /// decoding it in software, from [place] (else where it got to).
  void _needAppDrawing(String why, {Duration? place}) {
    if (_handedOver || _disposed) return;
    _handedOver = true;
    _stallTimer?.cancel();
    final id = _id;
    final v = videos.byId(id);
    _needsSoftware.add(id);
    PlaybackLog.add('Video${v == null ? '' : ' "${v.title}"'} won\'t show from the video chip ($why): '
        'the app decodes it and draws the picture instead');
    final length = _length();
    if (place != null && length > Duration.zero) {
      videos.savePlace(id, place, length, paused: true);
    } else {
      savePlace();
    }
    // Not from inside the page's own build or initState.
    scheduleMicrotask(() {
      if (!_disposed) onNeedAppDrawing?.call(id);
    });
  }

  /// A second after it started moving (with sound): the chip should be decoding the picture
  /// (0.2.8). Nothing there means the engine fell back to decoding it in software, which can't
  /// be drawn straight from the chip: sound and a black screen (DivX 3).
  Future<void> _checkChip(String id) async {
    if (_disposed || id != _id || !_chipMayBeTheProblem) return;
    String h;
    try {
      h = (await engine.getOption('hwdec-current')).trim();
    } catch (_) {
      return;
    }
    if (_disposed || id != _id) return;
    if (h.isEmpty || h == 'no') _fallBack('the chip isn\'t decoding it, so there\'s no picture');
  }

  /// Jumps in the clock that nobody asked for (0.2.8): XviD from an AVI decoded by the chip gives
  /// its pictures back out of order, and the clock jumps about with nothing on screen
  /// (Ratatouille: 17 jumps in 30 s). Three in 20 s means it isn't playing properly.
  void _watchClock(Duration at) {
    if (!seeksTracked) return;
    final prev = _prevAt;
    _prevAt = at;
    if (prev == null || (at - prev).abs() <= const Duration(milliseconds: 1500)) return;
    final now = DateTime.now();
    final seek = engine.lastSeek;
    if (seek != null && now.difference(seek) < const Duration(seconds: 3)) return; // the viewer's skip
    _selfJumps
      ..add(now)
      ..removeWhere((t) => now.difference(t) > const Duration(seconds: 20));
    if (_selfJumps.length < 3) return;
    _selfJumps.clear();
    _fallBack('its clock keeps jumping on its own', place: _openedAt ?? Duration.zero);
  }

  /// A video that won't play properly as it is (0.2.8): a server original goes to the server's
  /// converted copy (H.264, which every TV's chip plays: the Sony BRAVIA can't draw pictures the
  /// app decodes, they come out scrambled); a file drawn from the chip goes to the app decoding
  /// it. Remembered for the session, so next time it goes there straight away. False when
  /// there's nothing left to try.
  bool _fallBack(String why, {Duration? place}) {
    final address = _address;
    if (address != null && address.remote && !address.converted && !_triedConverted) {
      _needsSoftware.add(_id);
      _tryConverted(why, at: place);
      return true;
    }
    if (_chipMayBeTheProblem) {
      _needAppDrawing(why, place: place);
      return true;
    }
    return false;
  }

  void _tryConverted(String why, {Duration? at}) {
    final v = videos.byId(_id);
    PlaybackLog.add('Video${v == null ? '' : ' "${v.title}"'} won\'t play as it is ($why): asking the server for a converted copy');
    _triedConverted = true;
    _stallTimer?.cancel();
    // From where it got to (or [at]): the converted copy carries on.
    final from = at ?? (_fileOpen ? engine.position : _openedAt ?? Duration.zero);
    open(_id, converted: true, at: from > Duration.zero ? from : null);
  }

  /// A server video opened as it is but not moving after [stallLimit] (frozen on one picture, or
  /// never starting) while it's meant to be playing: a converted copy instead (0.2.7).
  void _checkStall() {
    final address = _address;
    if (_disposed || _moving || address == null || address.converted) return;
    final chip = _chipMayBeTheProblem;
    if (!chip && (!address.remote || _triedConverted)) return;
    if (!engine.isPlaying) {
      // Paused (by the user, or still loading): look again a bit later.
      _stallTimer = Timer(stallLimit, _checkStall);
      return;
    }
    final why = 'it didn\'t start moving within ${stallLimit.inSeconds} s';
    // (0.2.8) From the chip: the app decoding it comes first (it works without the server).
    _fallBack(why, place: _openedAt);
  }

  /// The length to save places against: the engine's, or for a converted server stream (which
  /// may not know its length) the video's own.
  Duration _length() {
    final d = engine.duration;
    if (d > Duration.zero) return d;
    return _address?.converted ?? false ? videos.byId(_id)?.duration ?? Duration.zero : Duration.zero;
  }

  /// Tells a server the video it was playing has stopped (closing, or moving on).
  void _reportStopped({Duration? at, Duration? length}) {
    final id = _reportedId;
    if (id == null) return;
    _reportedId = null;
    videos.playbackStopped(id, at ?? engine.position, length ?? _length());
  }

  /// [keepBurn]: the same video opened again with the picture subtitles chosen ([_burn]).
  Future<void> open(String id, {bool converted = false, Duration? at, bool keepBurn = false}) async {
    if (!converted) _reportStopped();
    _fileOpen = false;
    final v = videos.byId(id);
    _file = null;
    _previewSheets = null;
    _address = null;
    shownId.value = id;
    // Picture subtitles drawn in (14 Nov 2026) go with this video only; the next one picks them
    // again from the choice remembered for the collection.
    if (!keepBurn && id != _id) _burn = null;
    _id = id;
    if (!converted) _triedConverted = false;
    _lastAt = null;
    _played = Duration.zero;
    _moving = false;
    _stallTimer?.cancel();
    _chipChecked = false;
    _prevAt = null;
    _selfJumps.clear();
    _openedAt = null;
    problem = null;
    tracksSetUp = false;
    upNext = null;
    upNextAtCredits = false;
    _resetSegments();
    if (!converted) _opened++;
    if (v != null) unawaited(_readSegments(id, v));
    aid = 'auto';
    sid = 'auto';
    opening = true;
    notifyListeners();
    _upNextTimer?.cancel();
    // At the latest after 12 s: don't keep a spinner up for ever.
    _openingTimer?.cancel();
    _openingTimer = Timer(openingTimeout, shown);
    if (v == null) {
      problem = 'This video isn\'t there any more. Rescan your video folders to tidy the list.';
      notifyListeners();
      shown();
      return;
    }
    final place = videos.placeOf(v.id);
    var start = resumeAt(place, v.duration);
    // Settings › Videos: go back a little, more after a long break (like audiobooks).
    if (start > Duration.zero && place != null && _video.videoRewindOnResume) {
      final since = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(place.updatedMs));
      start -= PlayerModel.resumeRewind(since);
      if (start < Duration.zero) start = Duration.zero;
    }
    // A converted copy carries on from where the original stopped.
    if (at != null) start = at;
    // A file, or (0.2.1) a server's address with the sign-in in its headers.
    final address = await videos.playableAddress(v, converted: converted, start: start, burnSubtitle: _burn);
    if (_disposed || _id != id) return;
    if (address == null) {
      problem = videos.problemWith(v);
      notifyListeners();
      shown();
      return;
    }
    // (0.2.8) An old format (DivX 3, XviD…), or one that didn't play properly before. From a
    // server: the server's converted copy. A file (or a downloaded original): decoded in software,
    // so the app must draw the picture; drawn from the chip, the page starts again.
    final old = !converted && !address.converted && address.original && (isOldVideoFormat(v.videoCodec) || _needsSoftware.contains(v.id));
    if (old && address.remote) {
      PlaybackLog.add('Video "${v.title}" is in an old format (${v.videoCodec ?? 'found while playing'}): '
          'asking the server for a converted copy');
      _triedConverted = true;
      await open(id, converted: true, at: start, keepBurn: true);
      return;
    }
    if (old && drawing == VideoDrawing.chip && onNeedAppDrawing != null) {
      _handedOver = true;
      PlaybackLog.add('Video "${v.title}" is in an old format (${v.videoCodec ?? 'found while playing'}): '
          'the app decodes it and draws the picture');
      scheduleMicrotask(() {
        if (!_disposed) onNeedAppDrawing?.call(id);
      });
      return;
    }
    _software = old && drawing == VideoDrawing.app;
    if (drawing == VideoDrawing.app && engine.hasOptions) await engine.setOption('hwdec', _software ? 'no' : 'auto-safe');
    if (_disposed || _id != id) return;
    _address = address;
    _openedAt = address.startsAt ?? start;
    if ((address.remote || drawing == VideoDrawing.chip) && !address.converted) _stallTimer = Timer(stallLimit, _checkStall);
    // The seek preview opens the same video in a hidden player: files only (a server stream would
    // be fetched twice).
    _file = address.remote ? null : address.uri;
    // Previews made ahead of time on the PC (10 Dec 2026): beside the file, or from the PC service.
    _previewSheets = videos.previewSheets(v);
    _showInBar();
    // One thing at a time: the music pauses while a video plays.
    if (music.playing) await music.pause();
    await _applyEqualizer();
    stats?.started(v.episodeLabel == null ? v.title : '${v.collection} ${v.episodeLabel}');
    // A converted server stream already begins at [start] (the server starts it there) and keeps
    // the original's clock, so the player shouldn't move its times back to zero.
    final startsThere = address.startsAt != null && address.startsAt! > Duration.zero;
    if (engine.hasOptions) {
      await engine.setOption('rebase-start-time', startsThere ? 'no' : 'yes');
      // Streamed: a bigger buffer, on disk, and a short head start (0.2.12, VideoBuffer).
      for (final (name, value) in VideoBuffer.settings(streamed: address.remote)) {
        try {
          await engine.setOption(name, value);
        } catch (e) {
          PlaybackLog.add('Video buffer: mpv refused $name ($e)');
        }
      }
    }
    if (_disposed || _id != id) return;
    await engine.open(
      address.uri,
      start: startsThere || start <= Duration.zero ? null : start,
      headers: address.headers,
    );
    if (_disposed || _id != id) return;
    _fileOpen = true;
    speed = videos.speedFor(videos.keyOf(v));
    await engine.setRate(speed);
    if (_disposed) return;
    // A server video, streamed or (0.2.3) played from its downloaded copy: the server hears
    // where you got to either way (when it can be reached).
    if (address.remote || isRemoteVideoId(id)) {
      videos.playbackStarted(id, start, converted: address.converted);
      _reportedId = id;
    }
    notifyListeners();
    if (start > Duration.zero && !converted) onCarryOn?.call(start);
  }

  /// "Start over" after carrying on part-way through.
  Future<void> startOver() => engine.seek(Duration.zero);

  // ---- audio and subtitles ----

  List<MediaTrack> get audioTracks => engine.audioTracks;

  /// The subtitles to choose from. On the TVs and phone (14 Nov 2026), a server video's picture
  /// subtitles (DVD, Blu-ray) are offered as ones the server draws onto a converted copy
  /// (`burn:<its number>`), since the app can only draw text subtitles itself; the player's own
  /// picture tracks would only stay blank.
  List<MediaTrack> get subtitleTracks {
    final all = engine.subtitleTracks;
    final pictures = _pictureSubtitles();
    if (pictures.isEmpty) return all;
    return [
      for (final t in all) if (!isPictureSubtitleCodec(t.codec)) t,
      for (final p in pictures) MediaTrack('burn:${p.index}', title: p.label, language: p.language),
    ];
  }

  /// The picture subtitle the server draws onto the converted copy now playing (its number).
  int? _burn;

  /// A server video's picture subtitles, on a device that draws subtitles itself (Android).
  List<({int index, String label, String? language})> _pictureSubtitles() {
    if (drawing == VideoDrawing.none) return const [];
    final v = videos.byId(_id);
    if (v == null || !isRemoteVideoId(v.id)) return const [];
    return [
      for (final s in v.subtitles)
        if (serverSubtitleInfo(s) case final t? when t.format == null) (index: t.index, label: t.label, language: t.language),
    ];
  }

  /// Opens the same video again where it is: with picture subtitle [burn] drawn in by the server,
  /// or (null) without, as the original unless it needed a converted copy anyway.
  Future<void> _reopenWithBurn(int? burn) async {
    final at = engine.position;
    _burn = burn;
    PlaybackLog.add(burn == null
        ? 'Video: picture subtitles off, back to the video as it is'
        : 'Video: picture subtitles asked for, so the server draws them onto a converted copy');
    await open(_id, converted: _needsSoftware.contains(_id), at: at > Duration.zero ? at : null, keepBurn: true);
  }

  /// When the file's tracks are known: add the subtitle files beside it, then pick the audio and
  /// subtitles last chosen in this collection.
  Future<void> _setUpTracks() async {
    if (tracksSetUp) return;
    final real = engine.audioTracks.where((t) => t.isReal);
    if (real.isEmpty && engine.duration == Duration.zero) return; // not loaded yet
    tracksSetUp = true;
    final v = videos.byId(_id);
    if (v == null) return;
    if (engine.hasOptions) {
      for (final s in v.subtitles) {
        // Only files inside the video folders (a restored backup could name any path).
        if (!isUsableLocalFile(s, roots: settings.videoFolders, extensions: subtitleExtensions)) continue;
        final label = subtitleLabel(s, v.path);
        try {
          await engine.command(['sub-add', s, 'auto', '$label (file)', languageCodeFor(label) ?? '']);
        } catch (_) {}
      }
      // A server video's subtitle files (0.2.1), fetched with the same sign-in as the video.
      for (final s in _address?.subtitles ?? const <({String uri, String label, String? language})>[]) {
        try {
          await engine.command(['sub-add', s.uri, 'auto', '${s.label} (server)', s.language ?? '']);
        } catch (_) {}
      }
    }
    final choice = videos.trackChoiceFor(videos.keyOf(v));
    // Settings › Videos › Languages for this type (19 Dec 2026, Part 9): only where the collection
    // has no choice of its own.
    final byType = _video.languagesFor(videoType(v.category));
    await Future<void>.delayed(tracksSettle); // let the added files show up
    String? heard;
    if (choice.audio != null) {
      if (choice.audio!.off) {
        await engine.setAudioTrack(null);
      } else {
        final t = matchTrack(engine.audioTracks, choice.audio!);
        if (t != null) await engine.setAudioTrack(t.id);
        heard = t?.language;
      }
    } else {
      final real = [for (final t in engine.audioTracks) if (t.isReal) t];
      final t = pickSound<MediaTrack>(real, byType, language: (t) => t.language, title: (t) => t.title);
      if (t != null) {
        await engine.setAudioTrack(t.id);
        PlaybackLog.add('Video: sound in ${t.language} (Settings › Videos › Languages)');
      }
      heard = t?.language ?? (real.length == 1 ? real.first.language : null);
    }
    if (_burn != null) {
      // The server draws the subtitles into the picture: none of the player's on top.
      await engine.setSubtitleTrack(null);
    } else if (choice.subtitles != null) {
      if (choice.subtitles!.off) {
        await engine.setSubtitleTrack(null);
      } else {
        final t = matchTrack(subtitleTracks, choice.subtitles!);
        if (t != null && t.id.startsWith('burn:')) {
          // Picture subtitles chosen before (14 Nov 2026): the server draws them in.
          final n = int.tryParse(t.id.substring(5));
          if (n != null && !_disposed) {
            unawaited(_reopenWithBurn(n));
            return;
          }
        } else if (t != null) {
          await engine.setSubtitleTrack(t.id);
        }
      }
    } else {
      // Picture subtitles the server would have to draw in are left out here: choosing one means
      // opening the video again, which is only done when asked for in the player.
      final text = [for (final t in subtitleTracks) if (t.isReal && !t.id.startsWith('burn:')) t];
      switch (pickSubtitles<MediaTrack>(text, byType,
          language: (t) => t.language, title: (t) => t.title, soundLanguage: heard)) {
        case KeepSubtitles():
          break;
        case NoSubtitles():
          await engine.setSubtitleTrack(null);
        case UseSubtitles(:final track):
          await engine.setSubtitleTrack(track.id);
      }
    }
    await _readCurrentTracks();
  }

  /// Which audio and subtitle track the engine is really using ("auto" resolves to one).
  Future<void> _readCurrentTracks() async {
    if (!engine.hasOptions) return;
    try {
      final a = await engine.getOption('aid');
      final s = await engine.getOption('sid');
      if (!_disposed) {
        aid = a;
        sid = _burn != null ? 'burn:$_burn' : s;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// The listener chose an audio track (null: no sound); remembered for the whole collection.
  Future<void> chooseAudio(MediaTrack? t) async {
    await engine.setAudioTrack(t?.id);
    final collection = switch (videos.byId(_id)) { final VideoItem v => videos.keyOf(v), _ => null };
    if (collection != null) {
      videos.rememberTrackChoice(collection,
          audio: t == null ? TrackPick.none : TrackPick(language: t.language, title: t.title));
    }
    await _readCurrentTracks();
  }

  /// The listener chose subtitles (null: off); remembered for the whole collection.
  Future<void> chooseSubtitles(MediaTrack? t) async {
    final collection = switch (videos.byId(_id)) { final VideoItem v => videos.keyOf(v), _ => null };
    if (collection != null) {
      videos.rememberTrackChoice(collection,
          subtitles: t == null ? TrackPick.none : TrackPick(language: t.language, title: t.title));
    }
    // Picture subtitles drawn by the server (14 Nov 2026): on, off or another one means opening
    // the video again where it is; the choice just remembered is picked when it's open.
    final burn = t != null && t.id.startsWith('burn:') ? int.tryParse(t.id.substring(5)) : null;
    if (burn != _burn) {
      await _reopenWithBurn(burn);
      return;
    }
    if (burn != null) return;
    await engine.setSubtitleTrack(t?.id);
    await _readCurrentTracks();
  }

  // ---- skipping, speed, the volume and the equaliser (Settings › Videos) ----

  /// Back ([forward] false) or forward by the seconds set in Settings › Videos.
  void skip({required bool forward}) {
    final by = Duration(seconds: forward ? _video.videoSkipForwardSeconds : _video.videoSkipBackSeconds);
    var to = forward ? engine.position + by : engine.position - by;
    if (to < Duration.zero) to = Duration.zero;
    final length = engine.duration;
    if (length > Duration.zero && to > length) to = length;
    engine.seek(to);
  }

  /// A new speed, remembered for the rest of the collection.
  Future<void> setSpeed(double value) async {
    await engine.setRate(value);
    if (!_disposed) {
      speed = value;
      notifyListeners();
    }
    final v = videos.byId(_id);
    if (v != null) videos.rememberSpeed(videos.keyOf(v), value);
  }

  /// ↑ / ↓ on the video: the volume up or down by [step], up to the volume boost's top.
  void stepVolume(double step) => engine.setVolume(stepEngineVolume(engine.volume, step, _playback.maxVolume));

  /// The volume boost's top was lowered (or the boost turned off): bring a louder volume down.
  void _followVolumeTop() {
    final max = _playback.maxVolume;
    if (sliderVolume(engine.volume) > max + 0.01) engine.setVolume(engineVolume(max));
  }

  /// Sends the videos' equaliser preset to this player, if it changed (see [_chain]).
  Future<void> _applyEqualizer() => _chain.update();

  // ---- places and playing on ----

  /// Music started while the video plays: pause the video.
  void _onMusicChanged() {
    if (music.playing && engine.isPlaying) engine.pause();
  }

  /// The bottom bar and media keys show the video playing now, with next / previous where there
  /// are some (in the shuffle, when shuffling).
  void _showInBar() {
    final v = videos.byId(_id);
    if (v == null) return;
    final next = neighbour(v.id, forward: true), previous = neighbour(v.id, forward: false);
    watching?.showing(v,
        picture: videos.thumbFile(v),
        skipBack: _video.videoSkipBackSeconds,
        skipForward: _video.videoSkipForwardSeconds,
        onNext: next == null ? null : () => jump(forward: true),
        onPrevious: previous == null ? null : () => jump(forward: false),
        transport: transport);
  }

  void savePlace({bool end = false, bool quiet = false}) {
    if (!_fileOpen) return;
    final length = _length();
    if (length <= Duration.zero) return;
    final at = end ? length : engine.position;
    if (at <= Duration.zero) return;
    videos.savePlace(_id, at, length, paused: !engine.isPlaying, quiet: quiet && !end);
  }

  /// The end: counts as watched, then the next video in the collection starts after a countdown.
  void _finished() {
    if (_cutShort()) {
      _connectionLost();
      return;
    }
    savePlace(end: true);
    // Already counting down since the credits started (Part 9): let it carry on.
    if (upNext != null && (_upNextTimer?.isActive ?? false)) return;
    final next = neighbour(_id, forward: true);
    if (next == null || _disposed) return;
    upNext = next;
    upNextAtCredits = false;
    _countDown(next, 10);
  }

  /// A stream that stopped well before its end (0.2.30): the server or the Wi-Fi went, which the
  /// engine calls the end too. (Opened again and it doesn't even know how long it is: still gone.)
  bool _cutShort() {
    if (!(_address?.remote ?? false)) return false;
    final length = _length();
    return length > Duration.zero ? !isNearEnd(engine.position, length) : _reopened?.id == _id;
  }

  ({String id, Duration at, DateTime when})? _reopened;

  /// Keeps the place and opens the video again there; when that was just tried, says so instead.
  void _connectionLost() {
    final at = engine.position, last = _reopened, now = DateTime.now();
    final again = last != null && last.id == _id;
    // (An engine that couldn't open it again says 0:00.)
    if (!again || at > Duration.zero) savePlace();
    PlaybackLog.add('Video: the stream stopped at ${at.inSeconds} s of ${_length().inSeconds} s, before its end');
    if (again && (at <= last.at + const Duration(seconds: 5) || now.difference(last.when) < const Duration(minutes: 1))) {
      problem = 'The connection to the server was lost. Your place is kept.';
      notifyListeners();
      return;
    }
    _reopened = (id: _id, at: at, when: now);
    open(_id, converted: _address?.converted ?? false, at: at, keepBurn: true);
  }

  /// Up next: [next] opens after [seconds], counting down on the card.
  void _countDown(VideoItem next, int seconds) {
    countdown = seconds;
    notifyListeners();
    _upNextTimer?.cancel();
    _upNextTimer = Timer.periodic(upNextTick, (t) {
      if (_disposed) return t.cancel();
      if (countdown <= 1) {
        t.cancel();
        open(next.id);
      } else {
        countdown--;
        notifyListeners();
      }
    });
  }

  // ---- intros, recaps and credits (19 Dec 2026, Part 9) ----

  void _resetSegments() {
    segments = const [];
    skippable = null;
    autoSkip = null;
    skipped = null;
    _creditsDone = false;
    _noAuto.clear();
    _autoTimer?.cancel();
    _skippedTimer?.cancel();
  }

  Future<void> _readSegments(String id, VideoItem v) async {
    final found = await videos.segmentsFor(v);
    if (_disposed || _id != id || found.isEmpty) return;
    segments = found;
    PlaybackLog.add('Video "${v.title}": ${found.join(', ')}');
    final at = engine.position;
    if (at > Duration.zero) _followSegments(at);
  }

  /// Called as the video plays: the Skip button for an intro or recap (and skipping by itself,
  /// if chosen), and Next episode once the credits start.
  void _followSegments(Duration at) {
    if (segments.isEmpty || _disposed || opening) return;
    VideoSegment? now;
    for (final s in segments) {
      if ((s.kind == SegmentKind.intro || s.kind == SegmentKind.recap) && s.contains(at) && s.end - at > const Duration(seconds: 1)) {
        now = s;
        break;
      }
    }
    final mode = switch (now?.kind) {
      SegmentKind.intro => _video.skipIntros,
      SegmentKind.recap => _video.skipRecaps,
      _ => SkipMode.off,
    };
    if (mode == SkipMode.off) now = null;
    if (now != skippable) {
      skippable = now;
      _autoTimer?.cancel();
      autoSkip = null;
      if (now != null && mode == SkipMode.automatic && !_noAuto.contains(now) && (_video.autoSkipFirst || _opened > 1)) {
        _startAutoSkip(now);
      }
      notifyListeners();
    }
    VideoSegment? credits;
    for (final s in segments) {
      if (s.kind == SegmentKind.credits) credits = s;
    }
    if (credits == null) return;
    if (!_creditsDone && credits.contains(at)) {
      _creditsDone = true;
      _atCredits(credits);
    } else if (_creditsDone && at < credits.start - const Duration(seconds: 3)) {
      // Went back to before the credits: they count again when reached.
      _creditsDone = false;
      if (upNextAtCredits) cancelUpNext();
    }
  }

  void _startAutoSkip(VideoSegment s) {
    final wait = Duration(seconds: _video.autoSkipSeconds);
    if (wait <= Duration.zero) {
      Future.microtask(() => skipSegment(segment: s, automatic: true));
      return;
    }
    final started = DateTime.now();
    autoSkip = 0;
    _autoTimer = Timer.periodic(const Duration(milliseconds: 200), (t) {
      if (_disposed || skippable != s) return t.cancel();
      final done = DateTime.now().difference(started).inMilliseconds / wait.inMilliseconds;
      if (done >= 1) {
        t.cancel();
        skipSegment(segment: s, automatic: true);
      } else {
        autoSkip = done;
        notifyListeners();
      }
    });
  }

  /// The Skip button: jumps to the end of [s] (the intro or recap showing), with Undo for a few seconds.
  void skipSegment({VideoSegment? segment, bool automatic = false}) {
    final s = segment ?? skippable;
    if (s == null || _disposed) return;
    _autoTimer?.cancel();
    autoSkip = null;
    skippable = null;
    skipped = (segment: s, from: engine.position);
    engine.seek(s.end);
    PlaybackLog.add('Video: ${automatic ? 'skipped' : 'Skip pressed for'} the ${s.kind.word} (${s.start.inSeconds}–${s.end.inSeconds} s)');
    _skippedTimer?.cancel();
    _skippedTimer = Timer(const Duration(seconds: 6), () {
      if (_disposed) return;
      skipped = null;
      notifyListeners();
    });
    notifyListeners();
  }

  /// Undo after a skip: back to where it was, and not skipped by itself again this time.
  void undoSkip() {
    final s = skipped;
    if (s == null || _disposed) return;
    _skippedTimer?.cancel();
    skipped = null;
    _noAuto.add(s.segment);
    engine.seek(s.from);
    notifyListeners();
  }

  /// The credits started: the video counts as watched, and (an episode with another after it)
  /// Next episode shows, counting down unless there's a scene after the credits.
  void _atCredits(VideoSegment credits) {
    final length = _length();
    // Counts as watched now, not at the very end (the user's pick, 19 Dec 2026).
    if (length > Duration.zero && !(videos.placeOf(_id)?.watched ?? false)) {
      videos.savePlace(_id, length, length, paused: !engine.isPlaying, quiet: true);
      PlaybackLog.add('Video: the credits started, so it counts as watched');
    }
    if (!_video.nextAtCredits || upNext != null) return;
    final next = neighbour(_id, forward: true);
    if (next == null) return;
    // A "next time" preview straight after the credits is part of them.
    var end = credits.end;
    for (final s in segments) {
      if (s.kind == SegmentKind.preview && s.start - end <= const Duration(seconds: 5) && s.end > end) end = s.end;
    }
    final scene = length > Duration.zero && length - end > const Duration(seconds: 60);
    upNext = next;
    upNextAtCredits = true;
    if (_video.nextPlaysItself && !scene) {
      _countDown(next, _video.nextCountdownSeconds);
    } else {
      countdown = 0;
      _upNextTimer?.cancel();
      notifyListeners();
    }
  }

  /// Up next's Cancel.
  void cancelUpNext() {
    _upNextTimer?.cancel();
    upNext = null;
    upNextAtCredits = false;
    notifyListeners();
  }

  /// Up next's Play now.
  void playUpNextNow() {
    final next = upNext;
    if (next != null) open(next.id);
  }

  @override
  void dispose() {
    _disposed = true;
    _video.removeListener(_applySubtitleSize);
    // Save the place once this frame is done (telling the Videos tab during dispose would redraw
    // it while the widget tree is locked).
    final length = _length(), at = engine.position;
    final id = _id, library = videos;
    if (_fileOpen && length > Duration.zero && at > Duration.zero) {
      Future.microtask(() => library.savePlace(id, at, length, paused: true));
    }
    // A server video: the server hears that it stopped, and where (0.2.1).
    final reported = _reportedId;
    _reportedId = null;
    if (reported != null) Future.microtask(() => library.playbackStopped(reported, at, length));
    _saveTimer?.cancel();
    _upNextTimer?.cancel();
    _autoTimer?.cancel();
    _skippedTimer?.cancel();
    _openingTimer?.cancel();
    _stallTimer?.cancel();
    music.removeListener(_onMusicChanged);
    watching?.detach(transport);
    equalizer?.removeListener(_applyEqualizer);
    _chain.close();
    _playback.removeListener(_followVolumeTop);
    for (final s in _subs) {
      s.cancel();
    }
    stats?.dispose();
    engine.dispose();
    shownId.dispose();
    super.dispose();
  }
}

/// A video page's player as seen by [NowWatching] (the bottom bar and the system media controls).
/// The volume here is on the sliders' scale (0–100, or up to the volume boost's top, 0.1.62);
/// the engine's own number differs above 100 (models/volume_boost.dart). Was `MediaKitTransport`
/// in video_player_screen.dart until refactor phase 5.
class VideoEngineTransport implements VideoTransport, VolumeTop {
  VideoEngineTransport(this.engine, {double Function()? maxVolume}) : _maxVolume = maxVolume ?? (() => 100);
  final VideoEngine engine;
  final double Function() _maxVolume;

  @override
  double get maxVolume => _maxVolume();

  @override
  bool get playing => engine.isPlaying;
  @override
  Stream<bool> get playingStream => engine.playingStream;
  @override
  Duration get position => engine.position;
  @override
  Stream<Duration> get positionStream => engine.positionStream;
  @override
  Duration get duration => engine.duration;
  @override
  Stream<Duration> get durationStream => engine.durationStream;
  @override
  double get volume => sliderVolume(engine.volume);
  @override
  Stream<double> get volumeStream => engine.volumeStream.map(sliderVolume);
  @override
  double get rate => engine.rate;
  @override
  Future<void> play() => engine.play();
  @override
  Future<void> pause() => engine.pause();
  @override
  Future<void> seek(Duration to) => engine.seek(to);
  @override
  Future<void> setVolume(double volume) => engine.setVolume(engineVolume(volume.clamp(0.0, maxVolume)));
}

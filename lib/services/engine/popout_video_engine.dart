// The pop-out player's engine, as the main window sees it (19 Dec 2026, Part 9 step 4).
//
// The pop-out is a second window with its own Flutter engine and its own video player
// (lib/ui/popout/popout_app.dart). Everything that decides what plays (VideoSession: the place,
// Skip intro, Next episode, tracks, the bottom bar) stays in the main window, talking to that player
// through this [VideoEngine]: commands go over the "hometunes/popout" window channel ("cmd"), and the
// pop-out sends back what its player reports ("event"). So VideoSession works unchanged.
//
// The messages (both directions on [popoutChannel]):
//   main → pop-out  "cmd" {name, args}      a player command; the answer comes back as the result
//                   "ui"  {...}              what to draw over the picture (title, Skip, Up next)
//   pop-out → main  "ready"                   the pop-out is listening
//                   "event" {type, value}     what its player did (position, playing, tracks…)
//                   "action" {name, ...}      a button in the pop-out (skip, next, back…)
import 'dart:async';
import 'dart:typed_data';

import 'package:desktop_multi_window/desktop_multi_window.dart';

import 'video_engine.dart';

/// The channel the main window and the pop-out talk on.
const popoutChannel = WindowMethodChannel('hometunes/popout');

/// A track as it goes over the channel.
Map<String, Object?> trackToMap(MediaTrack t) =>
    {'id': t.id, 'title': t.title, 'language': t.language, 'codec': t.codec, 'channels': t.channels};

MediaTrack trackFromMap(Object? m) {
  final j = m is Map ? m : const {};
  String? s(String k) => j[k] is String ? j[k] as String : null;
  return MediaTrack(s('id') ?? 'no', title: s('title'), language: s('language'), codec: s('codec'), channels: s('channels'));
}

class PopoutVideoEngine implements VideoEngine {
  PopoutVideoEngine([this._send]);

  /// Sends a command (tests give their own).
  final Future<Object?> Function(String name, Object? args)? _send;

  final _completed = StreamController<bool>.broadcast();
  final _error = StreamController<String>.broadcast();
  final _position = StreamController<Duration>.broadcast();
  final _playing = StreamController<bool>.broadcast();
  final _buffering = StreamController<bool>.broadcast();
  final _duration = StreamController<Duration>.broadcast();
  final _volume = StreamController<double>.broadcast();
  final _sampleRate = StreamController<int?>.broadcast();
  final _tracks = StreamController<void>.broadcast();
  final _track = StreamController<void>.broadcast();

  @override
  bool isPlaying = false;
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = Duration.zero;
  @override
  double volume = 100;
  @override
  double rate = 1;
  @override
  List<MediaTrack> audioTracks = const [];
  @override
  List<MediaTrack> subtitleTracks = const [];
  @override
  DateTime? lastSeek;

  bool _disposed = false;

  /// What the pop-out's player reported ("event").
  void handleEvent(String type, Object? value) {
    if (_disposed) return;
    switch (type) {
      case 'position':
        position = Duration(milliseconds: (value as num?)?.toInt() ?? 0);
        _position.add(position);
      case 'playing':
        isPlaying = value == true;
        _playing.add(isPlaying);
      case 'buffering':
        _buffering.add(value == true);
      case 'duration':
        duration = Duration(milliseconds: (value as num?)?.toInt() ?? 0);
        _duration.add(duration);
      case 'volume':
        volume = (value as num?)?.toDouble() ?? volume;
        _volume.add(volume);
      case 'rate':
        rate = (value as num?)?.toDouble() ?? rate;
      case 'sampleRate':
        _sampleRate.add((value as num?)?.toInt());
      case 'tracks':
        final m = value is Map ? value : const {};
        audioTracks = [for (final t in (m['audio'] as List? ?? const [])) trackFromMap(t)];
        subtitleTracks = [for (final t in (m['subtitles'] as List? ?? const [])) trackFromMap(t)];
        _tracks.add(null);
      case 'track':
        _track.add(null);
      case 'completed':
        if (value == true) {
          isPlaying = false;
          position = duration;
        }
        _completed.add(value == true);
      case 'error':
        _error.add('$value');
    }
  }

  Future<Object?> _cmd(String name, [Object? args]) async {
    if (_disposed) return null;
    try {
      final send = _send;
      return send != null
          ? await send(name, args)
          : await popoutChannel.invokeMethod<Object?>('cmd', {'name': name, 'args': args});
    } catch (_) {
      return null; // the pop-out has gone
    }
  }

  @override
  Stream<bool> get completedStream => _completed.stream;
  @override
  Stream<String> get errorStream => _error.stream;
  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get bufferingStream => _buffering.stream;
  @override
  Stream<Duration> get durationStream => _duration.stream;
  @override
  Stream<double> get volumeStream => _volume.stream;
  @override
  Stream<int?> get sampleRateStream => _sampleRate.stream;
  @override
  Stream<void> get tracksStream => _tracks.stream;
  @override
  Stream<void> get trackStream => _track.stream;

  @override
  Future<void> open(String path, {Duration? start, Map<String, String>? headers}) async {
    // A new file: nothing is known about it until the pop-out says.
    audioTracks = const [];
    subtitleTracks = const [];
    duration = Duration.zero;
    position = start ?? Duration.zero;
    await _cmd('open', {'path': path, 'startMs': start?.inMilliseconds, 'headers': headers});
  }

  @override
  Future<void> play() => _cmd('play');
  @override
  Future<void> pause() => _cmd('pause');
  @override
  Future<void> playOrPause() => _cmd('playOrPause');
  @override
  Future<void> seek(Duration to) {
    lastSeek = DateTime.now();
    position = to;
    return _cmd('seek', to.inMilliseconds);
  }

  @override
  Future<void> setRate(double rate) {
    this.rate = rate;
    return _cmd('rate', rate);
  }

  @override
  Future<void> setVolume(double volume) {
    this.volume = volume;
    return _cmd('volume', volume);
  }

  @override
  Future<void> setAudioTrack(String? id) => _cmd('audio', id);
  @override
  Future<void> setSubtitleTrack(String? id) => _cmd('subtitles', id);

  @override
  bool get hasOptions => true;
  @override
  Future<void> setOption(String name, String value) => _cmd('setOption', [name, value]);
  @override
  Future<String> getOption(String name) async => '${await _cmd('getOption', name) ?? ''}';
  @override
  Future<void> command(List<String> args) => _cmd('command', args);
  @override
  Future<Uint8List?> screenshot() async {
    final b = await _cmd('screenshot');
    return b is Uint8List ? b : null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final c in [_completed, _error, _position, _playing, _buffering, _duration, _volume, _sampleRate, _tracks, _track]) {
      await c.close();
    }
  }
}

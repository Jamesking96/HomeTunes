// Turn the phone sideways and a playing video goes full screen (23 Dec 2026, the user's request);
// turn it upright again and it comes back to the page. For the video page and for music videos on
// Now Playing. It only follows the phone's own rotation, so with auto-rotate off nothing changes,
// and computers, tablets and TVs are left as they were. Settings › Videos can switch it off, or have
// it go while the video is paused too; it's only ever for a video that's open and in front.
//
// media_kit's full screen locks the screen sideways, which would stop it turning back, so full
// screen entered with the phone already sideways isn't locked. The Full screen button on an
// upright phone still turns and locks the picture as before.
//
// [TurnFullScreen] remembers where things have got to (one per player); [TurnFullScreenWatcher]
// goes round the video's controls, which exist both in the page and in full screen.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../services/device_kind.dart';

/// The width (the shorter side) from which a touch screen counts as a tablet.
const tabletSide = 600.0;

/// The shorter side of this phone's screen, or null when it isn't a phone (a computer, a tablet
/// or a TV). It's the same whichever way the phone is held.
double? phoneSideOf(BuildContext context) {
  if (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS) return null;
  if (DeviceKind.isTv) return null;
  final side = MediaQuery.sizeOf(context).shortestSide;
  return side > 0 && side < tabletSide ? side : null;
}

enum TurnAction { none, enter, leave }

class TurnFullScreen {
  /// Turning sideways may go full screen. Used up by going full screen (by turning or by the
  /// button), so leaving it while still sideways stays left; turning upright allows it again.
  bool _ready = true;

  /// Full screen was opened from upright, so media_kit is holding the screen sideways.
  bool _locked = false;

  bool _on = true, _phone = false, _sideways = false;

  /// What to do now. [on]: switched on in Settings; [playing]: the video is
  /// one to go full screen with now; [full]: asked from inside full screen; [inFront]: nothing is over the video
  /// (another tab, a dialog, another page).
  TurnAction next({
    bool on = true,
    required bool phone,
    required bool sideways,
    required bool playing,
    required bool full,
    required bool inFront,
  }) {
    _on = on;
    _phone = phone;
    _sideways = sideways;
    if (!phone || !on) return TurnAction.none;
    if (!sideways) {
      if (_locked) return TurnAction.none; // the screen is still on its way round
      _ready = true;
      return full && inFront ? TurnAction.leave : TurnAction.none;
    }
    if (full || !_ready || !playing || !inFront) return TurnAction.none;
    _ready = false;
    return TurnAction.enter;
  }

  /// For Video.onEnterFullscreen.
  Future<void> onEnter() async {
    _ready = false;
    if (_on && _phone && _sideways) {
      _locked = false;
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      return;
    }
    _locked = _phone;
    await defaultEnterNativeFullscreen();
  }

  /// For Video.onExitFullscreen.
  Future<void> onExit() async {
    _locked = false;
    await defaultExitNativeFullscreen();
  }
}

class TurnFullScreenWatcher extends StatefulWidget {
  const TurnFullScreenWatcher({
    super.key,
    required this.turn,
    this.on = _always,
    required this.playing,
    required this.changes,
    required this.child,
    this.full,
    this.onEnter,
    this.onLeave,
  });

  final TurnFullScreen turn;

  static bool _always() => true;

  /// Whether turning does anything (Settings › Videos), asked each time.
  final bool Function() on;

  /// Whether there's a picture to show and it's playing (or that doesn't matter), asked each time.
  final bool Function() playing;

  /// Anything that may change [playing].
  final List<Stream<Object?>> changes;
  final Widget child;

  /// Tests: stand-ins for media_kit's full screen.
  @visibleForTesting
  final bool? full;
  @visibleForTesting
  final VoidCallback? onEnter, onLeave;

  @override
  State<TurnFullScreenWatcher> createState() => _TurnFullScreenWatcherState();
}

class _TurnFullScreenWatcherState extends State<TurnFullScreenWatcher> {
  final List<StreamSubscription<Object?>> _subs = [];
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    for (final s in widget.changes) {
      _subs.add(s.listen((_) => _checkSoon()));
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  /// After the frame: turning the phone also swaps the app's layout, and pages can't be opened
  /// while that's being built.
  void _checkSoon() {
    if (_waiting || !mounted) return;
    _waiting = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (mounted) _check();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _check() {
    final size = MediaQuery.sizeOf(context);
    final action = widget.turn.next(
      on: widget.on(),
      phone: phoneSideOf(context) != null,
      // Wide enough to be a phone on its side, not a short strip in split screen.
      sideways: size.width > size.height && size.width >= 560,
      playing: widget.playing(),
      full: widget.full ?? isFullscreen(context),
      inFront: _inFront(),
    );
    switch (action) {
      case TurnAction.none:
        break;
      case TurnAction.enter:
        widget.onEnter != null ? widget.onEnter!() : unawaited(enterFullscreen(context));
      case TurnAction.leave:
        widget.onLeave != null ? widget.onLeave!() : unawaited(exitFullscreen(context));
    }
  }

  /// The video's tab is showing and no page or dialog is over it, in its own tab or the whole app.
  bool _inFront() {
    if (!Visibility.of(context)) return false;
    BuildContext? at = context;
    while (at != null) {
      final route = ModalRoute.of(at);
      if (route == null) return true;
      if (!route.isCurrent) return false;
      at = route.navigator?.context;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    // Looked at so that turning the phone, switching tab or closing a dialog checks again.
    MediaQuery.sizeOf(context);
    Visibility.of(context);
    ModalRoute.isCurrentOf(context);
    _checkSoon();
    return widget.child;
  }
}

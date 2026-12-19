// The pop-out player (Part 9, 19 Dec 2026) from the main window: popping a video out from its
// page or its ⋮ menu, and "Playing in the pop-out" on the bottom bar while it plays there.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/now_watching.dart';
import '../../state/popout_controller.dart';
import '../../state/video_shuffle.dart';
import '../nav.dart';

/// The pop-out player, when this app has one (the PC; not in tests).
PopoutController? popoutOf(BuildContext context) {
  if (!PopoutController.available) return null;
  try {
    return Provider.of<PopoutController?>(context, listen: false);
  } catch (_) {
    return null;
  }
}

/// Plays [videoId] in the pop-out from its place, pausing whatever video plays in this window
/// first. Back to HomeTunes in the pop-out opens its page here again. False (and a note) when it
/// couldn't be opened.
Future<bool> popOutVideo(BuildContext context, String videoId, {VideoShuffle? shuffle}) async {
  final popout = popoutOf(context);
  if (popout == null) return false;
  final nav = context.read<AppNav>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  popout.onBackToApp = (v, shuffle) => nav.openVideo(v, shuffle: shuffle);
  final here = Provider.of<NowWatching?>(context, listen: false)?.transport;
  // (A video already in the pop-out is closed by popOut, its place saved.)
  if (here != null && here.playing) await here.pause();
  final ok = await popout.popOut(videoId, shuffle: shuffle);
  if (!ok) messenger?.showSnackBar(const SnackBar(content: Text('The video couldn\'t be popped out.')));
  return ok;
}

/// Whether [videoId] is the video playing in the pop-out (redraws when that changes).
bool playingInPopout(BuildContext context, String? videoId) {
  if (videoId == null || !PopoutController.available) return false;
  PopoutController? popout;
  try {
    popout = Provider.of<PopoutController?>(context);
  } catch (_) {
    return false;
  }
  return popout != null && popout.active && popout.session?.id == videoId;
}

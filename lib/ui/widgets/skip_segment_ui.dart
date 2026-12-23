// Skip intro and Next episode on the video player (19 Dec 2026, Part 9 step 3).
//
// The user: "skip intros, and credits ... providing the "next episode" button as the ending of the
// show starts like Netflix does"; "show a button that we can press (provide a setting to enable auto
// skip and times for how long before it does the skip)". VideoSession says what's playing
// (skippable, autoSkip, skipped, upNext, upNextAtCredits); these draw it:
//   * [SkipSegmentButton]: "Skip intro" / "Skip recap" in the corner while it plays; with Skip
//     automatically it fills up before skipping. After a skip: "Skipped intro · Undo".
//   * [UpNextCard]: "Next episode in 10 s" (or "Next episode" with no countdown) with Play now and
//     Watch credits as the credits start; at the very end the usual "Up next in 10 s" and Cancel.
//   * [SegmentOverlay]: both, over the picture inside the player's own controls, so they show in
//     full screen too.
// The TV player draws its own versions with the remote's focus (tv_video_player.dart), using
// [upNextHeading] and [upNextCancelLabel] for the same words.
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart' show isFullscreen;

import '../../models/video_segments.dart';
import '../../state/video_session.dart';
import '../theme.dart';
import 'video_controls_look.dart' show overVideoBottom;

/// "Next episode in 10 s", "Next episode", "Up next in 10 s", "Up next (shuffled) in 10 s".
String upNextHeading(VideoSession s) {
  final what = s.upNextAtCredits ? 'Next episode' : (s.shuffle == null ? 'Up next' : 'Up next (shuffled)');
  return s.countdown > 0 ? '$what in ${s.countdown} s' : what;
}

/// "Watch credits" as the credits start, else "Cancel".
String upNextCancelLabel(VideoSession s) => s.upNextAtCredits ? 'Watch credits' : 'Cancel';

/// "Skipped intro".
String skippedText(SegmentKind k) => 'Skipped ${k.word}';

/// The Skip intro / recap button, or the Undo note just after a skip. Nothing otherwise.
class SkipSegmentButton extends StatelessWidget {
  const SkipSegmentButton({super.key, required this.session});
  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final s = session.skippable, done = session.skipped;
    if (s != null) {
      final fill = session.autoSkip;
      return Material(
        key: const ValueKey('video-skip-segment'),
        color: Colors.black.withValues(alpha: 0.75),
        shape: RoundedRectangleBorder(
          borderRadius: AppShape.circular(6),
          side: const BorderSide(color: Colors.white70),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => session.skipSegment(),
          child: Stack(children: [
            // Skip automatically: the button fills up before it skips.
            if (fill != null)
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: fill.clamp(0.0, 1.0),
                  child: const ColoredBox(color: Colors.white24),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(s.kind.button, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(width: 8),
                const Icon(Icons.skip_next_rounded, color: Colors.white, size: 20),
              ]),
            ),
          ]),
        ),
      );
    }
    if (done != null) {
      return Material(
        key: const ValueKey('video-skipped'),
        color: Colors.black.withValues(alpha: 0.75),
        borderRadius: AppShape.circular(6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(skippedText(done.segment.kind), style: const TextStyle(color: Colors.white70)),
            TextButton(onPressed: session.undoSkip, child: const Text('Undo')),
          ]),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Up next / Next episode: what's next, Play now and Cancel / Watch credits.
class UpNextCard extends StatelessWidget {
  const UpNextCard({super.key, required this.session});
  final VideoSession session;

  @override
  Widget build(BuildContext context) {
    final next = session.upNext;
    if (next == null) return const SizedBox.shrink();
    return Material(
      key: const ValueKey('video-up-next'),
      color: Colors.black87,
      borderRadius: AppShape.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(upNextHeading(session), style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(
              [?next.episodeLabel, next.title].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            TextButton(
              key: const ValueKey('video-up-next-cancel'),
              onPressed: session.cancelUpNext,
              child: Text(upNextCancelLabel(session)),
            ),
            FilledButton(
              key: const ValueKey('video-up-next-play'),
              onPressed: session.playUpNextNow,
              child: Text(session.upNextAtCredits ? 'Next episode' : 'Play now'),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// The Skip button (and, in full screen, the Up next card) over the picture, inside the player's
/// own controls so they're there in full screen too. The page draws the Up next card itself when
/// not in full screen.
class SegmentOverlay extends StatelessWidget {
  const SegmentOverlay({super.key, required this.session, required this.child});
  final VideoSession session;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final full = isFullscreen(context);
    return Stack(fit: StackFit.expand, children: [
      child,
      Positioned(
        right: 16,
        bottom: overVideoBottom(full: full, desktop: 88),
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => full && session.upNext != null
              ? UpNextCard(session: session)
              : session.upNext == null
                  ? SkipSegmentButton(session: session)
                  : const SizedBox.shrink(),
        ),
      ),
    ]);
  }
}

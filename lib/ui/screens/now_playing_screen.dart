// The full-screen "Now Playing" page, opened by tapping the mini player / desktop player bar.
//
// It shows the big cover, title and artist (or chapter and book for audiobooks), the seek bar,
// the transport buttons, the volume slider and a row of extras. Songs get Like, Lyrics and Queue buttons; books get
// Bookmark, Speed, Chapters, Bookmarks and (if music is waiting) "Back to music".
// Lyrics replace the cover on narrow screens and sit in a side panel on windows ≥900 px wide. On a
// PC a music video and the lyrics always show together (23 Dec 2026, the user's request): side by
// side, or the video on top in a narrow window, enlarged, in a small window and in full screen too.
// A song with a music video (0.1.40) shows the video, muted and in step with the song, in place
// of the cover (MusicVideoView) — straight away, or when the video button beside Lyrics is
// pressed if Settings › Music › "Play music videos automatically" is off. The button switches
// between the video and the cover for the song playing.
// Everything comes from PlayerModel, which this page watches.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../theme.dart';
import '../../models/track.dart';
import '../../state/library_model.dart';
import '../../state/player_model.dart';
import 'equalizer_screen.dart';
import '../widgets/always_on_top_button.dart';
import '../widgets/artwork.dart';
import '../widgets/bookmark_widgets.dart';
import '../widgets/listening_controls.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/music_video_view.dart';
import '../widgets/player_controls.dart';
import '../widgets/track_tile.dart';
import '../widgets/selectable_title.dart';
import '../../state/settings/settings_groups.dart' as prefs;

/// Full-screen player. For songs, the lyrics can be shown in place of the
/// cover (phones) or beside it (wide windows).
class NowPlayingScreen extends StatefulWidget {
  /// Open with the lyrics showing (otherwise as they were last time).
  final bool? showLyrics;
  const NowPlayingScreen({super.key, this.showLyrics});

  /// Whether lyrics were showing when Now Playing was last closed.
  static bool lyricsWereOpen = false;

  /// Whether the music video was enlarged when Now Playing was last closed (this session only).
  static bool videoWasEnlarged = false;

  // ---- small windows (0.1.72, the user's request) ----
  // These are in the page's own units (after Settings › Appearance › Shrink to fit small windows),
  // so with that on they're reached in a slightly smaller window. The window's own smallest size
  // is set in windows/runner/window_limits.h.

  /// With a music video showing: below this height the page becomes just the video, with the
  /// song's controls over the picture (they appear when the mouse moves, as in full screen).
  static const videoOnlyBelowHeight = 600.0;

  /// Without a video: the cover shrinks as the window does, fades, and goes below this size;
  /// after that the title, progress bar and buttons shrink together to fit.
  static const smallestCover = 96.0;

  /// Tests: stands in for the music video, which needs the video engine. Told whether the song's
  /// controls go over the picture.
  @visibleForTesting
  static Widget Function(bool overlay)? videoStandIn;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

/// Whether the lyrics are showing right now (they're never shown for books).
class _NowPlayingScreenState extends State<NowPlayingScreen> {
  /// A notifier, so the button and the lyrics over a full-screen music video share it.
  late final ValueNotifier<bool> _lyrics = ValueNotifier(widget.showLyrics ?? NowPlayingScreen.lyricsWereOpen)
    ..addListener(_lyricsChanged);

  /// Remembers the choice for next time (this session only).
  void _lyricsChanged() {
    NowPlayingScreen.lyricsWereOpen = _lyrics.value;
    if (mounted) setState(() {});
  }

  void _toggleLyrics() => _lyrics.value = !_lyrics.value;

  @override
  void dispose() {
    _lyrics.dispose();
    super.dispose();
  }

  // The playing song's music video file, looked up once per song (it checks the disk).
  String? _videoKey;
  String? _videoFile;

  /// The video button's choice (video or cover), and the song it was made for.
  String? _videoChoiceFor;
  bool _videoChoice = false;

  /// The music video fills the middle of the page (beside the lyrics, when they're on).
  bool _bigVideo = NowPlayingScreen.videoWasEnlarged;

  /// Keeps the one music video playing when the page switches between its usual layout and the
  /// video-only one in a small window (0.1.72), instead of starting it again.
  final _videoViewKey = GlobalKey();
  void _toggleBigVideo() {
    setState(() => _bigVideo = !_bigVideo);
    NowPlayingScreen.videoWasEnlarged = _bigVideo;
  }
  String? _videoOf(Track t) {
    final key = '${t.id}\u0000${t.video}';
    if (key != _videoKey) {
      _videoKey = key;
      _videoFile = context.read<LibraryModel>().videoFileFor(t);
    }
    return _videoFile;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PlayerModel>();
    final t = p.current;
    final book = p.book;
    // Can happen if the queue is cleared while this page is open.
    if (t == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: Text('Nothing playing')));
    }
    final size = MediaQuery.sizeOf(context);
    // Cover size: fit the shorter side of the window, within sensible limits.
    final artSize = (size.shortestSide - 64).clamp(160.0, 460.0);
    final accent = Theme.of(context).colorScheme.primary;
    // Books don't have lyrics, so ignore the toggle while one is playing.
    final lyrics = _lyrics.value && book == null;
    final wide = size.width >= 900;
    // Keyed by song id so the lyrics view starts fresh (and loads new lyrics) on each song change.
    Widget lyricsIn({bool large = true}) => LyricsView(key: ValueKey(t.id), track: t, large: large);
    final lyricsPanel = lyricsIn();
    // Music video (0.1.40): songs only, and only while the setting / video button is on.
    final videoFile = book == null ? _videoOf(t) : null;
    final videosOn = context.select<prefs.PlaybackSettings, bool>((s) => s.showMusicVideos);
    final autoPlay = context.select<prefs.PlaybackSettings, bool>((s) => s.autoPlayMusicVideos);
    // Settings › Music: play it straight away, or only when the video button is pressed. The
    // button's choice lasts for this song.
    final showVideo = videosOn && (_videoChoiceFor == t.id ? _videoChoice : autoPlay);
    final cover = Artwork(track: t, size: artSize, radius: 8);
    final videoShown = videoFile != null && showVideo;
    // On a PC there's room for both, whatever the window's shape.
    final pc = switch (defaultTargetPlatform) {
      TargetPlatform.windows || TargetPlatform.macOS || TargetPlatform.linux => true,
      _ => false,
    };
    final both = pc && videoShown && lyrics;
    // Enlarged: as big as the middle of the page allows.
    final big = videoShown && _bigVideo;
    // The music video, the same one in either layout (its key keeps it playing).
    Widget musicVideo({required bool overlay}) {
      if (NowPlayingScreen.videoStandIn case final standIn?) return KeyedSubtree(key: _videoViewKey, child: standIn(overlay));
      return MusicVideoView(
          key: _videoViewKey,
          file: videoFile!,
          fallback: cover,
          enlarged: big,
          onToggleEnlarge: _toggleBigVideo,
          overlayControls: overlay,
          lyrics: pc ? _lyrics : null,
          onClose: () => Navigator.of(context).pop(),
        );
    }
    // Without a video (0.1.72): the cover fits the space left over, fading as it nears
    // [smallestCover] and gone below it. Drawn at its usual size and scaled, so the picture
    // isn't loaded again at every size while the window is dragged.
    final fittedCover = LayoutBuilder(builder: (context, box) {
      final side = [artSize, box.maxWidth, box.maxHeight].reduce((a, b) => a < b ? a : b);
      if (side < NowPlayingScreen.smallestCover) return const SizedBox.shrink(key: ValueKey('now-playing-no-cover'));
      return Opacity(
        opacity: ((side - NowPlayingScreen.smallestCover) / 60).clamp(0.0, 1.0),
        child: SizedBox.square(
          key: const ValueKey('now-playing-cover'),
          dimension: side,
          child: FittedBox(child: cover),
        ),
      );
    });

    return Scaffold(
      body: LayoutBuilder(builder: (context, page) {
      // A short window with the music video showing (0.1.72): just the video, filling the page,
      // with the song's controls over it as in full screen. On a PC the lyrics, when on, go with it.
      if (videoShown && page.maxHeight < NowPlayingScreen.videoOnlyBelowHeight) {
        return ColoredBox(
          key: const ValueKey('now-playing-video-only'),
          color: Colors.black,
          child: SafeArea(
            child: both
                ? VideoWithLyrics(video: musicVideo(overlay: true), lyrics: lyricsIn)
                : Center(child: musicVideo(overlay: true)),
          ),
        );
      }
      // Background: a soft wash of the accent colour fading into the normal background.
      return Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [accent.withValues(alpha: 0.35), AppColors.bg, AppColors.bg],
          ),
        ),
        child: SafeArea(
          child: Row(children: [
            // Left (or only) column: top bar, cover or lyrics, then the controls.
            Expanded(child: Column(children: [
              // Top bar
              Row(children: [
                IconButton(
                  icon: const Icon(Icons.keyboard_arrow_down, size: 32),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Column(children: [
                    Text('PLAYING FROM', style: TextStyle(fontSize: 11, letterSpacing: 1.2, color: AppColors.textDim)),
                    Text(p.queue.contextLabel ?? 'Your library',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
                if (book != null)
                  IconButton(
                    tooltip: 'Go to book',
                    icon: const Icon(Icons.menu_book_outlined),
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.read<AppNav>().openBook(book);
                    },
                  )
                else
                  TrackMenuButton(track: t, closeRouteFirst: true),
                // Now Playing covers the player bar, so the pin is here too (0.1.60, the PC).
                const AlwaysOnTopButton(),
              ]),
              // Middle and controls (0.1.72): the controls keep their size while they fit, and the
              // middle (cover, video or lyrics) takes what's left. In a short window the cover goes
              // first, then the controls shrink together to fit (scaled down only, never up).
              Expanded(child: LayoutBuilder(builder: (context, area) => Column(children: [
              // The middle area: lyrics on narrow screens when turned on, else the cover.
              Expanded(
                child: both && !wide
                    ? VideoWithLyrics(video: musicVideo(overlay: false), lyrics: lyricsIn)
                    : lyrics && !wide
                    ? lyricsPanel
                    // Swipe the cover left / right: next / previous song, or skip in a book (0.1.17).
                    : PlayerSwipe(
                        child: Container(
                          // The whole area takes the swipe, not just the picture.
                          color: Colors.transparent,
                          alignment: Alignment.center,
                          child: Padding(
                            padding: EdgeInsets.all(big ? 8 : 24),
                            child: videoShown
                                // Wider than the cover, as videos are, but not across a whole big
                                // window unless it's been enlarged.
                                ? ConstrainedBox(
                                    constraints: big
                                        ? const BoxConstraints()
                                        : BoxConstraints(maxWidth: (artSize * 16 / 9).clamp(artSize, 960.0)),
                                    child: musicVideo(overlay: false),
                                  )
                                : fittedCover,
                          ),
                        ),
                      ),
              ),
              ConstrainedBox(
                key: const ValueKey('now-playing-controls'),
                constraints: BoxConstraints(maxHeight: area.maxHeight),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                // Controls are capped at 560 px wide so they don't stretch across big windows.
                width: area.maxWidth < 560 ? area.maxWidth : 560,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  // Title line (song title, or current chapter for books), with the
                  // artist / book below it.
                  // Tapping that second line opens the artist's or the book's page.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (book != null)
                            const _ChapterTitle()
                          else
                            SelectableTitle(t.title, maxLines: 1,
                                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                          InkWell(
                            onTap: () {
                              Navigator.of(context).pop();
                              if (book != null) {
                                context.read<AppNav>().openBook(book);
                              } else {
                                context.read<AppNav>().openArtist(t.albumArtist);
                              }
                            },
                            child: Text(book != null ? '${book.title} · ${book.author}' : t.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 16, color: AppColors.textDim)),
                          ),
                        ]),
                      ),
                      // Songs get a heart; books get a quick "bookmark this spot" button.
                      if (book == null)
                        const LikeButton()
                      else
                        IconButton(
                          tooltip: 'Bookmark this spot',
                          icon: const Icon(Icons.bookmark_add_outlined),
                          onPressed: () => addBookmarkNow(context),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: SeekBar()),
                  const SizedBox(height: 4),
                  const TransportControls(),
                  // Volume, across the controls (0.1.22). This page covers the desktop player
                  // bar, so without it there'd be no volume while the cover or lyrics are open.
                  const Padding(
                    padding: EdgeInsets.fromLTRB(24, 4, 24, 0),
                    child: VolumeControl(sliderWidth: null),
                  ),
                  // Bottom row of extras. Different buttons for songs and books.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    child: Row(children: [
                      // A cloud icon when the song streams from the music server.
                      if (!t.isLocal)
                        Tooltip(
                          message: 'Streaming from your server',
                          child: Icon(Icons.cloud_outlined, color: AppColors.textDim, size: 20),
                        ),
                      // Any playback error takes up the spare space; otherwise a spacer
                      // pushes the buttons to the right.
                      if (p.lastError != null)
                        Expanded(
                          child: Text(p.lastError!,
                              maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                        )
                      else
                        const Spacer(),
                      IconButton(
                        tooltip: 'Equaliser',
                        icon: const Icon(Icons.equalizer),
                        onPressed: () => openEqualizer(context, forBooks: book != null),
                      ),
                      if (book != null) ...[
                        const SpeedButton(),
                        IconButton(
                          tooltip: 'Chapters',
                          icon: const Icon(Icons.format_list_bulleted),
                          onPressed: () => showChaptersSheet(context),
                        ),
                        IconButton(
                          tooltip: 'Bookmarks',
                          icon: const Icon(Icons.bookmarks_outlined),
                          onPressed: () => showBookmarksSheet(context),
                        ),
                      ],
                      if (book != null && p.hasWaitingMusic)
                        TextButton.icon(
                          icon: const Icon(Icons.library_music_outlined, size: 18),
                          label: const Text('Back to music'),
                          onPressed: p.resumeMusic,
                        ),
                      // Songs with a music video: switch between the video and the cover (0.1.40),
                      // for this song. Settings › Music says whether videos start by themselves.
                      if (videoFile != null && videosOn)
                        IconButton(
                          key: const ValueKey('music-video-button'),
                          tooltip: showVideo ? 'Show the cover' : 'Play the music video',
                          icon: Icon(showVideo ? Icons.music_video : Icons.music_video_outlined, color: showVideo ? accent : null),
                          onPressed: () => setState(() {
                            _videoChoiceFor = t.id;
                            _videoChoice = !showVideo;
                          }),
                        ),
                      if (book == null)
                        IconButton(
                          tooltip: lyrics ? 'Hide lyrics' : 'Lyrics',
                          icon: Icon(Icons.lyrics_outlined, color: lyrics ? accent : null),
                          onPressed: _toggleLyrics,
                        ),
                      // A book's "queue" is its files; the chapter list covers that.
                      if (book == null)
                        IconButton(
                          tooltip: 'Queue',
                          icon: const Icon(Icons.queue_music),
                          onPressed: () => openQueue(context),
                        ),
                    ]),
                  ),
                ]),
              ),
                ),
              ),
            ]))), // the middle-and-controls Column, its LayoutBuilder and its Expanded
            ])), // the left column and its Expanded
            // Right-hand lyrics panel on wide windows.
            if (lyrics && wide)
              Container(
                width: (size.width * 0.42).clamp(360.0, 620.0),
                margin: const EdgeInsets.fromLTRB(0, 16, 16, 16),
                decoration: BoxDecoration(
                  color: AppColors.surface.withValues(alpha: 0.85),
                  borderRadius: AppShape.circular(12),
                ),
                child: lyricsPanel,
              ),
          ]),
        ),
      );
      }),
    );
  }
}

/// A music video and the lyrics in a window without room for the usual side panel (a PC): side by
/// side, or in a narrow window the video on top, never more than half the height.
class VideoWithLyrics extends StatelessWidget {
  const VideoWithLyrics({super.key, required this.video, required this.lyrics});
  final Widget video;

  /// Told whether there's room for the big text.
  final Widget Function({bool large}) lyrics;

  /// From this width they're side by side.
  static const sideBySide = 620.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final beside = box.maxWidth >= sideBySide;
        final width = (box.maxWidth * 0.42).clamp(260.0, 460.0);
        final picturePart = (box.maxWidth * 9 / 16).clamp(0.0, box.maxHeight / 2);
        final large = beside ? width >= 380 : box.maxHeight - picturePart >= 300;
        final panel = Padding(
          padding: beside ? const EdgeInsets.fromLTRB(4, 8, 8, 8) : const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Material(
            color: AppColors.surface.withValues(alpha: 0.85),
            borderRadius: AppShape.circular(12),
            clipBehavior: Clip.antiAlias,
            child: lyrics(large: large),
          ),
        );
        final picture = Padding(padding: const EdgeInsets.all(4), child: Center(child: video));
        if (beside) {
          return Row(children: [
            Expanded(child: picture),
            SizedBox(width: width, child: panel),
          ]);
        }
        return Column(children: [
          SizedBox(height: picturePart, child: picture),
          Expanded(child: panel),
        ]);
      });
}

/// The chapter being listened to, kept up to date as the book plays.
class _ChapterTitle extends StatelessWidget {
  const _ChapterTitle();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PlayerModel>();
    // Rebuild on every position tick so the title changes as soon as a new chapter starts.
    return StreamBuilder<Duration>(
      stream: p.positionStream,
      builder: (context, _) {
        final title = p.currentChapter?.title ?? p.current?.title ?? '';
        return SelectableTitle(title, maxLines: 1, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800));
      },
    );
  }
}

// The manga and comics reader (manga plan, step 2, 24 Dec 2026). It opens over the whole window
// (music carries on playing underneath) on the page you left off at.
//
// Three ways to read, remembered for each series: left to right and right to left turn a page at a
// time (comic_reader/paged.dart), Scroll down is one long strip (comic_reader/strip.dart), which a
// file made of tall strips starts with by itself. On the PC two pages can sit side by side.
//
//  * PC: arrow keys, Space, Page Up / Down, Home / End, the wheel, or a click on the left or right of
//    the page; Ctrl + wheel, + and - or a double-click zoom; F or F11 fills the screen; Esc leaves.
//  * Phone: swipe or tap the sides; pinch or double-tap to zoom.
//  * Both have zoom buttons at the bottom. A tap in the middle shows or hides the bars.
//
// Your place is saved as you go (ComicsModel.savePlace); reaching the last page marks it finished,
// and the next volume or chapter is offered.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart' show defaultEnterNativeFullscreen, defaultExitNativeFullscreen;
import 'package:provider/provider.dart';

import '../../models/comic.dart';
import '../../services/comic_cut.dart';
import '../../services/comic_file.dart';
import '../../state/comics_model.dart';
import '../../state/server_comics.dart';
import '../../state/settings/settings_groups.dart' as prefs;

part 'comic_reader/paged.dart';
part 'comic_reader/picture.dart';
part 'comic_reader/strip.dart';

bool get _touch => defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;

/// What the bars and keys ask of whichever way of reading is showing.
abstract interface class _Reading {
  /// Shows [page].
  void goTo(int page);

  /// A page (or most of a screen) on or back.
  void turn(int by);

  /// A small step up or down (the ↑ ↓ keys).
  void nudge(int by);
  void zoomBy(double factor, [Offset? at]);
  void zoomOff();
}

class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({super.key, required this.series, required this.book, this.open});
  final ComicSeries series;
  final ComicBook book;

  /// Opens a book's file (tests give their own; the app asks JellyfinComics).
  final Future<ComicPages> Function(ComicBook)? open;

  @override
  State<ComicReaderScreen> createState() => _ComicReaderScreenState();
}

class _ComicReaderScreenState extends State<ComicReaderScreen> with WidgetsBindingObserver {
  late final ComicsModel _comics = context.read<ComicsModel>();
  late final Future<ComicPages> Function(ComicBook) _openFile = widget.open ?? context.read<JellyfinComics>().open;
  late ComicBook _book = widget.book;
  ComicPages? _file;
  String? _problem;

  /// Counts openings, so one that arrives after another was asked for is dropped.
  int _opening = 0;
  ComicStyle _style = ComicStyle.leftToRight;

  /// The page the bars show, and the place to save: the page at the top, and how far down it.
  int _page = 0;
  int _top = 0;
  double _down = 0;

  /// The last page has been seen: no place is saved any more.
  bool _done = false;
  bool _atEnd = false;
  bool _bars = true;
  bool _full = false;

  /// The slider's page while it's being dragged.
  int? _dragging;
  Timer? _saving;
  double _wheel = 0;
  Duration? _wheelAt, _wheelTurned;

  /// The keys stay with the page, whatever button was clicked last.
  final _keys = FocusNode(debugLabel: 'comic reader');

  /// Pages are big pictures: room for the ones either side while reading, and the usual after.
  late final int _usualCache = PaintingBinding.instance.imageCache.maximumSizeBytes;

  /// What's reading now (the pages or the strip), as its State. A new key for each book and way of
  /// reading, so nothing of the last one is carried over.
  GlobalKey _reading = GlobalKey();

  /// How far it's zoomed (1: as it fits), for the buttons.
  double _zoom = 1;
  _Reading? get _now => switch (_reading.currentState) { final _Reading r => r, _ => null };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PaintingBinding.instance.imageCache.maximumSizeBytes = math.max(_usualCache, 256 << 20);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _start(_book);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keys.dispose();
    _opening++;
    _savePlace();
    _letGo(_file);
    PaintingBinding.instance.imageCache.maximumSizeBytes = _usualCache;
    if (_full) unawaited(defaultExitNativeFullscreen());
    if (_touch) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values));
    // The tab and the series' page show the new place.
    WidgetsBinding.instance.addPostFrameCallback((_) => _comics.announce());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _savePlace();
  }

  /// Closes [file] and forgets its pictures.
  static void _letGo(ComicPages? file) {
    if (file == null) return;
    ComicPageImage.forget(file);
    for (var i = 0; i < file.count; i++) {
      PaintingBinding.instance.imageCache.evict(ComicPageImage(file, i));
      for (var n = 0; n < comicPieces(file.sizeOf(i)?.height ?? 0).length; n++) {
        PaintingBinding.instance.imageCache.evict(ComicPageImage(file, i, piece: n));
      }
    }
    unawaited(file.close());
  }

  Future<void> _start(ComicBook book) async {
    final mine = ++_opening;
    _savePlace();
    final old = _file;
    setState(() {
      _book = book;
      _file = null;
      _problem = null;
      _done = _atEnd = false;
      _reading = GlobalKey();
      _zoom = 1;
      _dragging = null;
    });
    _letGo(old);
    _keys.requestFocus();
    try {
      final file = await _openFile(book);
      if (!mounted || mine != _opening) return unawaited(file.close());
      final place = _comics.placeOf(book);
      final at = place == null || place.pages != file.count ? null : place;
      setState(() {
        _file = file;
        _style = _comics.styleOf(widget.series) ?? (file.tall ? ComicStyle.scroll : ComicStyle.leftToRight);
        _page = _top = at?.page ?? 0;
        _down = at?.down ?? 0;
      });
    } on ComicException catch (e) {
      if (mounted && mine == _opening) setState(() => _problem = e.message);
    } catch (_) {
      if (mounted && mine == _opening) setState(() => _problem = 'This comic couldn\'t be opened.');
    }
  }

  // ---- where you are ----

  /// Pages [first] to [last] are showing.
  void _onPages(int first, int last) {
    if (first == _page && !_atEnd && (last < _file!.count - 1 || _done)) return;
    setState(() {
      _page = _top = first;
      _down = 0;
      _atEnd = false;
      if (_bars && first != 0) _hideBars();
    });
    _seen(last);
  }

  void _onStrip(int middle, int top, double down, bool end) {
    _top = top;
    _down = down;
    if (middle != _page) setState(() => _page = middle);
    end ? _seen(_file!.count - 1) : _saveSoon();
  }

  void _seen(int last) {
    if (last >= _file!.count - 1 && !_done) {
      _done = true;
      _saving?.cancel();
      _comics.readToEnd(_book);
    } else {
      _saveSoon();
    }
  }

  void _saveSoon() {
    if (_done) return;
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 600), _savePlace);
  }

  void _savePlace() {
    _saving?.cancel();
    final f = _file;
    if (f == null || _done) return;
    // Just looked at the cover: that isn't started.
    if (_top == 0 && _down == 0 && _comics.placeOf(_book) == null) return;
    _comics.savePlace(_book, page: _top, pages: f.count, down: _down);
  }

  // ---- the bars and the screen ----

  void _hideBars() {
    _bars = false;
    if (_touch) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
  }

  void _toggleBars() => setState(() {
        if (_bars) return _hideBars();
        _bars = true;
        if (_touch) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values));
      });

  Future<void> _toggleFull() async {
    if (_touch) return;
    setState(() => _full = !_full);
    _full ? await defaultEnterNativeFullscreen() : await defaultExitNativeFullscreen();
  }

  void _setStyle(ComicStyle style) {
    if (style == _style) return;
    setState(() {
      _style = style;
      _reading = GlobalKey();
      _zoom = 1;
      _top = _page;
      _down = 0;
    });
    _comics.setStyle(widget.series, style);
  }

  ComicBook? get _next => widget.series.after(_book);

  void _nextBook() {
    final n = _next;
    if (n != null) _start(n);
  }

  bool get _scrolls => _style == ComicStyle.scroll;

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey, r = _now;
    final rtl = _style == ComicStyle.rightToLeft;
    void Function()? act;
    if (k == LogicalKeyboardKey.escape) {
      act = _full ? _toggleFull : () => Navigator.of(context).maybePop();
    } else if (k == LogicalKeyboardKey.f11 || k == LogicalKeyboardKey.keyF) {
      act = e is KeyRepeatEvent ? () {} : _toggleFull;
    } else if (r == null) {
      return KeyEventResult.ignored;
    } else if (k == LogicalKeyboardKey.arrowRight) {
      act = () => r.turn(rtl ? -1 : 1);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      act = () => r.turn(rtl ? 1 : -1);
    } else if (k == LogicalKeyboardKey.pageDown || (k == LogicalKeyboardKey.space && !HardwareKeyboard.instance.isShiftPressed)) {
      act = () => r.turn(1);
    } else if (k == LogicalKeyboardKey.pageUp || k == LogicalKeyboardKey.space) {
      act = () => r.turn(-1);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      act = () => r.nudge(1);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      act = () => r.nudge(-1);
    } else if (k == LogicalKeyboardKey.home) {
      act = () => r.goTo(0);
    } else if (k == LogicalKeyboardKey.end) {
      act = () => r.goTo(_file!.count - 1);
    } else if (k == LogicalKeyboardKey.equal || k == LogicalKeyboardKey.add || k == LogicalKeyboardKey.numpadAdd) {
      act = () => r.zoomBy(1.25);
    } else if (k == LogicalKeyboardKey.minus || k == LogicalKeyboardKey.numpadSubtract) {
      act = () => r.zoomBy(0.8);
    } else if (k == LogicalKeyboardKey.digit0 || k == LogicalKeyboardKey.numpad0) {
      act = r.zoomOff;
    }
    if (act == null) return KeyEventResult.ignored;
    act();
    return KeyEventResult.handled;
  }

  /// The mouse wheel: Ctrl zooms; otherwise it turns pages (the strip scrolls by itself).
  void _onWheel(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed) {
      _now?.zoomBy(e.scrollDelta.dy < 0 ? 1.15 : 1 / 1.15, e.localPosition);
      return;
    }
    if (_scrolls) return;
    final at = e.timeStamp, last = _wheelAt, turned = _wheelTurned;
    _wheelAt = at;
    if (last == null || at - last > const Duration(milliseconds: 300)) _wheel = 0;
    _wheel += e.scrollDelta.dy;
    // A notch is a page; a touchpad's many small ones add up to it.
    if (_wheel.abs() < 40 || (turned != null && at - turned < const Duration(milliseconds: 120))) return;
    _wheelTurned = at;
    _now?.turn(_wheel > 0 ? 1 : -1);
    _wheel = 0;
  }

  // ---- drawing ----

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final two = context.select<prefs.LayoutSettings, bool>((l) => l.comicsTwoPages);
    final size = MediaQuery.sizeOf(context);
    final room = size.width > size.height * 1.1;
    final Widget body;
    if (_problem != null) {
      body = _Message(
        text: _problem!,
        actions: [
          FilledButton(key: const ValueKey('comic-again'), onPressed: () => _start(_book), child: const Text('Try again')),
          TextButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Back')),
        ],
      );
    } else if (file == null) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final end = _EndCard(
        done: _book.label,
        next: _next,
        onNext: _nextBook,
        onBack: () => Navigator.of(context).maybePop(),
      );
      body = _scrolls
          ? _Strip(
              key: _reading,
              file: file,
              page: _top,
              down: _down,
              end: end,
              onWhere: _onStrip,
              onZoom: _zoomed,
              onTap: _toggleBars,
            )
          : _Paged(
              key: _reading,
              file: file,
              page: _page,
              rightToLeft: _style == ComicStyle.rightToLeft,
              two: two && room,
              end: end,
              onPages: _onPages,
              onEnd: () => setState(() => _atEnd = true),
              onNextBook: _nextBook,
              onZoom: _zoomed,
              onMiddle: _toggleBars,
            );
    }
    final barsUp = _bars || file == null || _dragging != null;
    return Theme(
      // Always dark: the page is what should be bright.
      data: ThemeData(brightness: Brightness.dark, colorScheme: ColorScheme.fromSeed(seedColor: Theme.of(context).colorScheme.primary, brightness: Brightness.dark)),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _keys,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Listener(
            onPointerSignal: _onWheel,
            child: Stack(fit: StackFit.expand, children: [
              body,
              _bar(barsUp, top: true, child: _topBar(two, room)),
              if (file != null)
                _bar(
                  barsUp,
                  top: false,
                  // In a wide window it all fits in one row, covering less of the page.
                  child: size.width >= 700
                      ? Row(children: [Expanded(child: _bottomBar(file)), _zoomButtons(), const SizedBox(width: 8)])
                      : Column(mainAxisSize: MainAxisSize.min, children: [_zoomButtons(), _bottomBar(file)]),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _bar(bool up, {required bool top, required Widget child}) => Positioned(
        left: 0,
        right: 0,
        top: top ? 0 : null,
        bottom: top ? null : 0,
        child: IgnorePointer(
          ignoring: !up,
          child: ExcludeFocus(
            child: AnimatedOpacity(
              opacity: up ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.82),
                child: SafeArea(top: top, bottom: !top, child: child),
              ),
            ),
          ),
        ),
      );

  Widget _topBar(bool two, bool room) => SizedBox(
        height: 56,
        child: Row(children: [
          IconButton(
            key: const ValueKey('comic-close'),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.series.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
              if (_book.label != widget.series.name)
                Text(_book.label,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Colors.white70)),
            ]),
          ),
          if (!_scrolls && room)
            IconButton(
              key: const ValueKey('comic-two'),
              tooltip: two ? 'One page at a time' : 'Two pages side by side',
              icon: Icon(two ? Icons.menu_book : Icons.menu_book_outlined, color: two ? Theme.of(context).colorScheme.primary : null),
              onPressed: () => context.read<prefs.LayoutSettings>().setComicsTwoPages(!two),
            ),
          PopupMenuButton<ComicStyle>(
            key: const ValueKey('comic-style'),
            tooltip: 'How this series reads',
            icon: const Icon(Icons.swap_horiz),
            onSelected: _setStyle,
            itemBuilder: (_) => [
              for (final s in ComicStyle.values)
                CheckedPopupMenuItem(key: ValueKey('comic-style-${s.name}'), value: s, checked: s == _style, child: Text(s.label)),
            ],
          ),
          if (!_touch)
            IconButton(
              key: const ValueKey('comic-full'),
              tooltip: _full ? 'Leave full screen' : 'Full screen',
              icon: Icon(_full ? Icons.fullscreen_exit : Icons.fullscreen),
              onPressed: _toggleFull,
            ),
          const SizedBox(width: 4),
        ]),
      );

  void _zoomed(double z) {
    if ((z - _zoom).abs() > 0.004) setState(() => _zoom = z);
  }

  /// Zoom out, how far it is (press it to go back to 100%), zoom in (the user, 24 Dec 2026).
  Widget _zoomButtons() => Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
        IconButton(
          key: const ValueKey('comic-zoom-out'),
          tooltip: 'Zoom out',
          icon: const Icon(Icons.zoom_out),
          onPressed: _zoom <= (_scrolls ? _Strip.least : 1) + 0.005 ? null : () => _now?.zoomBy(0.8),
        ),
        SizedBox(
          width: 76,
          child: TextButton(
            key: const ValueKey('comic-zoom'),
            onPressed: () => _now?.zoomOff(),
            child: Text('${(_zoom * 100).round()}%'),
          ),
        ),
        IconButton(
          key: const ValueKey('comic-zoom-in'),
          tooltip: 'Zoom in',
          icon: const Icon(Icons.zoom_in),
          onPressed: _zoom >= (_scrolls ? _Strip.most : _ZoomableState._most) - 0.005 ? null : () => _now?.zoomBy(1.25),
        ),
      ]);

  Widget _bottomBar(ComicPages file) {
    final previous = widget.series.before(_book), next = _next;
    final at = _dragging ?? _page;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(children: [
        IconButton(
          key: const ValueKey('comic-previous'),
          tooltip: previous?.label,
          icon: const Icon(Icons.skip_previous),
          onPressed: previous == null ? null : () => _start(previous),
        ),
        SizedBox(
          width: 76,
          child: Text(
            _atEnd && _dragging == null ? 'The end' : '${at + 1} / ${file.count}',
            key: const ValueKey('comic-page'),
            textAlign: TextAlign.center,
          ),
        ),
        Expanded(
          child: file.count < 2
              ? const SizedBox()
              // It fills the way the pages go.
              : Directionality(
                  textDirection: _style == ComicStyle.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
                  child: ExcludeFocus(
                    child: Slider(
                      key: const ValueKey('comic-slider'),
                      max: file.count - 1.0,
                      value: at.toDouble().clamp(0, file.count - 1.0),
                      onChanged: (v) => setState(() => _dragging = v.round()),
                      onChangeEnd: (v) {
                        setState(() => _dragging = null);
                        _now?.goTo(v.round());
                      },
                    ),
                  ),
                ),
        ),
        IconButton(
          key: const ValueKey('comic-next'),
          tooltip: next?.label,
          icon: const Icon(Icons.skip_next),
          onPressed: next == null ? null : _nextBook,
        ),
      ]),
    );
  }
}

/// After the last page: what's next.
class _EndCard extends StatelessWidget {
  const _EndCard({required this.done, required this.next, required this.onNext, required this.onBack});
  final String done;
  final ComicBook? next;
  final VoidCallback onNext;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => ExcludeFocus(child: _Message(
        text: next == null ? 'You\'ve finished $done.\nThat\'s the last one.' : 'You\'ve finished $done.',
        actions: [
          if (next != null)
            FilledButton.icon(
              key: const ValueKey('comic-read-next'),
              icon: const Icon(Icons.arrow_forward),
              label: Text('Read ${next!.label}', overflow: TextOverflow.ellipsis),
              onPressed: onNext,
            ),
          TextButton(key: const ValueKey('comic-end-back'), onPressed: onBack, child: const Text('Back to the series')),
        ],
      ));
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.actions});
  final String text;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
            const SizedBox(height: 20),
            Wrap(spacing: 12, runSpacing: 8, alignment: WrapAlignment.center, children: actions),
          ]),
        ),
      );
}

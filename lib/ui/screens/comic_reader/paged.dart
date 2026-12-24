part of '../comic_reader_screen.dart';

/// What each turn of the page shows, in reading order. One at a time, or ([two]) two side by side: the
/// cover on its own, and any picture that's already two pages wide ([wide]) too.
@visibleForTesting
List<List<int>> comicViews(int count, {required bool two, bool Function(int page)? wide}) {
  if (!two) return [for (var i = 0; i < count; i++) [i]];
  bool alone(int i) => i == 0 || (wide?.call(i) ?? false);
  final out = <List<int>>[];
  for (var i = 0; i < count; i++) {
    if (!alone(i) && i + 1 < count && !alone(i + 1)) {
      out.add([i, i + 1]);
      i++;
    } else {
      out.add([i]);
    }
  }
  return out;
}

/// A page (or two) at a time, left to right or right to left.
class _Paged extends StatefulWidget {
  const _Paged({
    super.key,
    required this.file,
    required this.page,
    required this.rightToLeft,
    required this.two,
    required this.end,
    required this.onPages,
    required this.onEnd,
    required this.onNextBook,
    required this.onZoom,
    required this.onMiddle,
  });
  final ComicPages file;

  /// Where to start.
  final int page;
  final bool rightToLeft;
  final bool two;
  final Widget end;
  final void Function(int first, int last) onPages;
  final VoidCallback onEnd;
  final VoidCallback onNextBook;
  final ValueChanged<double> onZoom;
  final VoidCallback onMiddle;

  @override
  State<_Paged> createState() => _PagedState();
}

class _PagedState extends State<_Paged> implements _Reading {
  late List<List<int>> _views = _make();
  late int _at = _viewOf(widget.page);
  late final PageController _pages = PageController(initialPage: _at);

  /// Where a turn is heading, while it slides.
  int? _heading;
  bool _zoomed = false;
  int _fingers = 0;
  final _zoomers = <int, GlobalKey<_ZoomableState>>{};

  ComicPages get _file => widget.file;

  List<List<int>> _make() => comicViews(_file.count, two: widget.two, wide: (i) {
        final s = _file.sizeOf(i);
        return s != null && s.width > s.height;
      });

  int _viewOf(int page) => math.max(0, _views.indexWhere((v) => v.contains(page)));

  @override
  void initState() {
    super.initState();
    _file.sizes.addListener(_regroup);
    if (widget.two) _file.measureAll();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _shown(_at);
    });
  }

  @override
  void didUpdateWidget(_Paged old) {
    super.didUpdateWidget(old);
    if (old.two != widget.two) {
      if (widget.two) _file.measureAll();
      _regroup();
    }
  }

  @override
  void dispose() {
    _file.sizes.removeListener(_regroup);
    _pages.dispose();
    super.dispose();
  }

  /// Pages pair up differently: two pages switched on or off, or a double picture found. The page
  /// being looked at stays.
  void _regroup() {
    final next = _make();
    if (listEquals([for (final v in next) v.length], [for (final v in _views) v.length])) return;
    final page = _at < _views.length ? _views[_at].first : null;
    setState(() {
      _views = next;
      _at = page == null ? next.length : _viewOf(page);
      _heading = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pages.hasClients) return;
      if (_pages.page?.round() != _at) _pages.jumpToPage(_at);
      _shown(_at);
    });
  }

  void _shown(int i) {
    _at = i;
    if (_zoomed) setState(() => _zoomed = false);
    widget.onZoom(1); // each page starts as it fits
    if (i >= _views.length) return widget.onEnd();
    widget.onPages(_views[i].first, _views[i].last);
    // The next two turns and the one before are fetched now.
    for (final j in [i + 1, i + 2, i - 1]) {
      if (j < 0 || j >= _views.length) continue;
      for (final p in _views[j]) {
        unawaited(precacheImage(ComicPageImage(_file, p), context, onError: (_, _) {}));
      }
    }
  }

  @override
  void turn(int by) {
    final to = (_heading ?? _at) + by;
    if (to > _views.length) return widget.onNextBook();
    if (to < 0) return;
    _heading = to;
    _pages.animateToPage(to, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic).whenComplete(() {
      if (_heading == to) _heading = null;
    });
  }

  @override
  void nudge(int by) => turn(by);

  @override
  void goTo(int page) => _pages.jumpToPage(_viewOf(page));

  @override
  void zoomBy(double factor, [Offset? at]) => _zoomers[_at]?.currentState?.zoomBy(factor, at);
  @override
  void zoomOff() => _zoomers[_at]?.currentState?.zoomTo(1);

  void _finger(int by) {
    final n = math.max(0, _fingers + by);
    // Two fingers are a pinch: the pages keep still for it.
    if ((n > 1) != (_fingers > 1)) setState(() {});
    _fingers = n;
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _finger(1),
        onPointerUp: (_) => _finger(-1),
        onPointerCancel: (_) => _finger(-1),
        child: PageView.builder(
          controller: _pages,
          reverse: widget.rightToLeft,
          physics: _zoomed || _fingers > 1 ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(parent: ClampingScrollPhysics()),
          onPageChanged: (i) {
            // (A turn over several pages only stops at the last of them.)
            if (_heading == null || _heading == i) _shown(i);
          },
          itemCount: _views.length + 1,
          itemBuilder: (context, i) {
            if (i == _views.length) {
              return GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onMiddle, child: widget.end);
            }
            final v = _views[i];
            return _Zoomable(
              key: _zoomers[i] ??= GlobalKey(),
              onZoom: (scale) {
                if (i != _at) return;
                final z = scale > 1.01;
                if (z != _zoomed) setState(() => _zoomed = z);
                widget.onZoom(scale);
              },
              onLeft: () => turn(widget.rightToLeft ? 1 : -1),
              onRight: () => turn(widget.rightToLeft ? -1 : 1),
              onMiddle: widget.onMiddle,
              child: v.length == 1
                  ? _Picture(file: _file, page: v.single)
                  : Row(
                      textDirection: widget.rightToLeft ? TextDirection.rtl : TextDirection.ltr,
                      children: [
                        // Each against the fold.
                        for (final (n, p) in v.indexed)
                          Expanded(
                            child: _Picture(
                              file: _file,
                              page: p,
                              alignment: (n == 0) != widget.rightToLeft ? Alignment.centerRight : Alignment.centerLeft,
                            ),
                          ),
                      ],
                    ),
            );
          },
        ),
      );
}

/// Taps on the sides and the middle, and a second tap or click in the middle, told apart without
/// making a tap on the sides wait.
mixin _Taps<T extends StatefulWidget> on State<T> {
  Timer? _second;
  Offset _first = Offset.zero;

  /// A tap that might be the first of two: [once] runs when no second follows, else [twice] at once.
  void tapOrDouble(Offset at, {required VoidCallback once, required void Function(Offset at) twice}) {
    if (_second?.isActive ?? false) {
      _second!.cancel();
      if ((at - _first).distance < 60) return twice(at);
    }
    _first = at;
    _second = Timer(const Duration(milliseconds: 250), () {
      if (mounted) once();
    });
  }

  @override
  void dispose() {
    _second?.cancel();
    super.dispose();
  }
}

/// A view that can be zoomed and moved about, with places to tap.
class _Zoomable extends StatefulWidget {
  const _Zoomable({super.key, required this.child, required this.onZoom, required this.onLeft, required this.onRight, required this.onMiddle});
  final Widget child;
  final ValueChanged<double> onZoom;
  final VoidCallback onLeft;
  final VoidCallback onRight;
  final VoidCallback onMiddle;

  @override
  State<_Zoomable> createState() => _ZoomableState();
}

class _ZoomableState extends State<_Zoomable> with _Taps {
  final _view = TransformationController();
  static const _most = 5.0;
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _view.addListener(() {
      final scale = _view.value.getMaxScaleOnAxis(), z = scale > 1.01;
      if (z != _zoomed) setState(() => _zoomed = z);
      widget.onZoom(scale);
    });
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  void zoomBy(double factor, [Offset? at]) => zoomTo(_view.value.getMaxScaleOnAxis() * factor, at);

  void zoomTo(double scale, [Offset? at]) {
    final size = context.size ?? Size.zero;
    final s = scale.clamp(1.0, _most);
    if (s <= 1.01) {
      _view.value = Matrix4.identity();
      return;
    }
    final point = at ?? size.center(Offset.zero);
    // What's under [point] stays there; the edges never come inside the window.
    final scene = _view.toScene(point);
    final x = (point.dx - scene.dx * s).clamp(size.width * (1 - s), 0.0);
    final y = (point.dy - scene.dy * s).clamp(size.height * (1 - s), 0.0);
    _view.value = Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  void _tap(TapUpDetails d) {
    final w = context.size?.width ?? 0, x = d.localPosition.dx;
    if (!_zoomed && x < w * 0.3) return widget.onLeft();
    if (!_zoomed && x > w * 0.7) return widget.onRight();
    tapOrDouble(d.localPosition, once: widget.onMiddle, twice: (at) => zoomTo(_zoomed ? 1 : 2.5, at));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _tap,
        child: InteractiveViewer(
          transformationController: _view,
          minScale: 1,
          maxScale: _most,
          panEnabled: _zoomed,
          // On the PC the wheel turns pages; Ctrl + wheel comes through [zoomBy].
          scaleEnabled: _touch,
          child: SizedBox.expand(child: widget.child),
        ),
      );
}

part of '../comic_reader_screen.dart';

/// Every page one under another, to scroll down through.
///
/// A page's height isn't known until it's there, so the list is built out from the page it starts on
/// (the CustomScrollView's `center`): pages above it grow upwards and never push what's being read.
class _Strip extends StatefulWidget {
  const _Strip({super.key, required this.file, required this.page, required this.down, required this.end, required this.onWhere, required this.onZoom, required this.onTap});
  final ComicPages file;

  /// Where to start: the page, and how far down it (0 to 1).
  final int page;
  final double down;
  final Widget end;

  /// The page in the middle of the window, the one at its top and how far down that is, and whether
  /// the last page's end has been reached.
  final void Function(int middle, int top, double down, bool end) onWhere;
  final ValueChanged<double> onZoom;
  final VoidCallback onTap;

  /// On a computer a strip is this wide at most, until it's zoomed.
  static const usual = 820.0;

  /// How far it zooms out and in.
  static const least = 0.5, most = 4.0;

  @override
  State<_Strip> createState() => _StripState();
}

class _StripState extends State<_Strip> with _Taps implements _Reading {
  final _scroll = ScrollController();
  final _across = ScrollController();
  final _window = GlobalKey();
  late int _start = widget.page;
  Key _center = UniqueKey();
  double _zoom = 1;
  Size _size = Size.zero;

  /// How far down the starting page to go once its height is known; null once done or scrolled.
  late double? _restore = widget.down > 0 ? widget.down : null;
  final _shown = <int, _StripPageState>{};
  final _fingers = <int, Offset>{};
  double _spread = 0, _zoomBefore = 1;

  ComicPages get _file => widget.file;
  double get _width => (_touch ? _size.width : math.min(_size.width, _Strip.usual)) * _zoom;

  @override
  void dispose() {
    _scroll.dispose();
    _across.dispose();
    super.dispose();
  }

  /// Called by a page when it learns its height (after the frame that uses it).
  void _measured(int page) {
    final r = _restore;
    if (r == null || page != _start || !_scroll.hasClients) return;
    final h = _shown[page]?.context.size?.height;
    if (h == null) return;
    _restore = null;
    _scroll.jumpTo(r * h);
  }

  void _where() {
    final box = _window.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    int? middle, top;
    var down = 0.0, end = false;
    for (final e in _shown.entries) {
      final r = e.value.context.findRenderObject();
      if (r is! RenderBox || !r.attached || !r.hasSize || r.size.height == 0) continue;
      final y = r.localToGlobal(Offset.zero, ancestor: box).dy, h = r.size.height;
      if (y <= 1 && y + h > 1) {
        top = e.key;
        down = (-y / h).clamp(0.0, 1.0);
      }
      if (y <= box.size.height / 2 && y + h > box.size.height / 2) middle = e.key;
      if (e.key == _file.count - 1 && _file.sizeOf(e.key) != null && y + h <= box.size.height + 40) end = true;
    }
    middle ??= top;
    if (middle == null) return;
    widget.onWhere(middle, top ?? middle, top == null ? 0 : down, end);
  }

  @override
  void goTo(int page) {
    setState(() {
      _start = page;
      _center = UniqueKey();
      _restore = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _where();
    });
  }

  void _glide(double by, int ms) {
    if (!_scroll.hasClients) return;
    _restore = null;
    final p = _scroll.position;
    _scroll.animateTo((p.pixels + by).clamp(p.minScrollExtent, p.maxScrollExtent),
        duration: Duration(milliseconds: ms), curve: Curves.easeOutCubic);
  }

  @override
  void turn(int by) => _glide(by * _size.height * 0.85, 260);
  @override
  void nudge(int by) => _glide(by * 140.0, 120);
  @override
  void zoomBy(double factor, [Offset? at]) => _setZoom(_zoom * factor, at);
  @override
  void zoomOff() => _setZoom(1);

  /// Zooming makes the strip wider (and its pages taller); what's at [at] stays there.
  void _setZoom(double zoom, [Offset? at]) {
    final to = zoom.clamp(_Strip.least, _Strip.most);
    if (to == _zoom || !_scroll.hasClients) return;
    final by = to / _zoom, point = at ?? _size.center(Offset.zero);
    final x = _across.hasClients ? _across.offset : 0.0;
    _scroll.position.correctPixels((_scroll.position.pixels + point.dy) * by - point.dy);
    setState(() => _zoom = to);
    widget.onZoom(to);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_across.hasClients) return;
      _across.jumpTo(((x + point.dx) * by - point.dx).clamp(0.0, _across.position.maxScrollExtent));
    });
  }

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch) return;
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length != 2) return;
    _spread = (_fingers.values.first - _fingers.values.last).distance;
    _zoomBefore = _zoom;
    setState(() {}); // a pinch: scrolling stops for it
  }

  void _move(PointerMoveEvent e) {
    if (!_fingers.containsKey(e.pointer)) return;
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length != 2 || _spread < 20) return;
    final a = _fingers.values.first, b = _fingers.values.last;
    _setZoom(_zoomBefore * (a - b).distance / _spread, (a + b) / 2);
  }

  void _up(PointerEvent e) {
    if (_fingers.remove(e.pointer) != null && _fingers.length == 1) setState(() {});
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        _size = box.biggest;
        final width = _width;
        Widget page(int i) => _StripPage(key: ValueKey('comic-strip-$i'), strip: this, page: i, width: width);
        final physics = _fingers.length > 1 ? const NeverScrollableScrollPhysics() : null;
        return Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => tapOrDouble(d.localPosition, once: widget.onTap, twice: (at) => _setZoom(_zoom > 1.01 ? 1 : 2, at)),
            child: NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n.metrics.axis != Axis.vertical) return false;
                if (n is ScrollStartNotification && n.dragDetails != null) _restore = null;
                if (n is ScrollUpdateNotification || n is ScrollEndNotification) _where();
                return false;
              },
              child: SingleChildScrollView(
                controller: _across,
                scrollDirection: Axis.horizontal,
                physics: physics,
                child: SizedBox(
                  key: _window,
                  width: math.max(width, box.maxWidth),
                  height: box.maxHeight,
                  child: CustomScrollView(
                    controller: _scroll,
                    center: _center,
                    physics: physics,
                    scrollCacheExtent: ScrollCacheExtent.pixels(box.maxHeight * 3),
                    slivers: [
                      SliverList.builder(itemCount: _start, itemBuilder: (_, i) => page(_start - 1 - i)),
                      SliverList.builder(
                        key: _center,
                        itemCount: _file.count - _start + 1,
                        itemBuilder: (_, i) => _start + i < _file.count ? page(_start + i) : SizedBox(height: 320, child: widget.end),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      });
}

class _StripPage extends StatefulWidget {
  const _StripPage({super.key, required this.strip, required this.page, required this.width});
  final _StripState strip;
  final int page;
  final double width;

  @override
  State<_StripPage> createState() => _StripPageState();
}

class _StripPageState extends State<_StripPage> {
  ComicPages get _file => widget.strip._file;
  late bool _known = _file.sizeOf(widget.page) != null;

  @override
  void initState() {
    super.initState();
    widget.strip._shown[widget.page] = this;
    _file.sizes.addListener(_sizes);
    _tell();
  }

  @override
  void dispose() {
    if (widget.strip._shown[widget.page] == this) widget.strip._shown.remove(widget.page);
    _file.sizes.removeListener(_sizes);
    super.dispose();
  }

  void _sizes() {
    if (_known || _file.sizeOf(widget.page) == null) return;
    setState(() => _known = true);
    _tell();
  }

  void _tell() {
    if (!_known) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.strip._measured(widget.page);
      widget.strip._where();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = _file.sizeOf(widget.page);
    // Until it's known: about what a page like this usually is.
    final ratio = s == null || s.width == 0 ? (_file.tall ? 8.0 : 1.5) : s.height / s.width;
    // To whole dots of the screen, so pieces and pages meet without a line between them.
    final dots = MediaQuery.devicePixelRatioOf(context);
    double snap(double v) => (v * dots).round() / dots;
    final height = widget.width * ratio;
    final pieces = s == null ? const <(int, int)>[] : comicPieces(s.height);
    return Center(
      child: Padding(
        // Strips run on into each other; pages get a small gap.
        padding: EdgeInsets.only(bottom: _file.tall ? 0 : 8),
        child: SizedBox(
          width: widget.width,
          height: snap(height),
          child: pieces.length < 2
              ? _Picture(file: _file, page: widget.page, fit: BoxFit.fill)
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  for (final (n, (from, rows)) in pieces.indexed)
                    SizedBox(
                      height: snap(height * (from + rows) / s!.height) - snap(height * from / s.height),
                      child: _Picture(file: _file, page: widget.page, piece: n, fit: BoxFit.fill),
                    ),
                ]),
        ),
      ),
    );
  }
}

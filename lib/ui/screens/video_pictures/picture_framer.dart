// "Move and scale" (23 Dec 2026, the user: "when choosing images for the poster and background, add
// a selector that lets us scale and move the image before setting it"): the step between choosing a
// picture (a file, a frame, a search result) and setting it. The picture is dragged and scaled under
// a frame the shape of where it will show; what's inside the frame is kept.
//   - drag, or the arrow keys: move; the wheel, a pinch, the slider, + and -: scale;
//   - a poster can be made smaller than its frame: the blurred copy that [PosterPicture] always puts
//     behind a poster fills the rest (so "the whole picture" is still possible);
//   - a background's frame is the shape of the top of the page in this window. Some of the picture
//     under the frame is kept too, for windows and phones where the top of the page is less wide.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/video_item.dart' show PictureShape;
import '../../../services/video_thumbnails.dart' show imageToJpeg;
import '../../theme.dart';

/// The picture in [bytes], at most [maxWidth] wide (enough to scale into). Throws if it isn't one.
Future<ui.Image> decodePicture(List<int> bytes, {int maxWidth = 3840}) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(Uint8List.fromList(bytes));
    final codec = await ui.instantiateImageCodecWithSize(buffer,
        getTargetSize: (w, h) => w <= maxWidth ? const ui.TargetImageSize() : ui.TargetImageSize(width: maxWidth));
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  } catch (_) {
    throw const FormatException('That isn\'t a picture HomeTunes can read');
  }
}

/// Where a frame sits on a picture: the sums behind [showPictureFramer], in the picture's pixels.
@immutable
class PictureFraming {
  /// [scale] 1 just covers the frame. [allowSmaller]: down to the whole picture inside the frame.
  factory PictureFraming({
    required Size image,
    required double aspect,
    double scale = 1,
    Offset? center,
    bool allowSmaller = false,
  }) {
    final cover = math.min(image.width, image.height * aspect);
    final least = allowSmaller ? cover / math.max(image.width, image.height * aspect) : 1.0;
    final z = scale.clamp(least, most);
    final w = cover / z, h = w / aspect;
    final at = center ?? image.center(Offset.zero);
    // The picture always fills the frame, or (when smaller) sits in the middle of it.
    double keep(double v, double part, double whole) => part >= whole ? whole / 2 : v.clamp(part / 2, whole - part / 2);
    return PictureFraming._(image, aspect, z, least, allowSmaller,
        Rect.fromCenter(center: Offset(keep(at.dx, w, image.width), keep(at.dy, h, image.height)), width: w, height: h));
  }

  const PictureFraming._(this.image, this.aspect, this.scale, this.least, this.allowSmaller, this.frame);

  static const most = 6.0;

  final Size image;
  final double aspect, scale, least;
  final bool allowSmaller;

  /// The frame, on the picture (bigger than it on one side when [scale] is under 1).
  final Rect frame;

  /// The same part as an ordinary wide picture (16:9), for Jellyfin's own apps, which draw a
  /// background over the whole screen: down from the frame's top, or up from the picture's bottom.
  Rect get wideCrop {
    final r = crop();
    final h = math.min(image.height, r.width * 9 / 16);
    final top = math.min(r.top, image.height - h);
    return Rect.fromLTWH(r.left, top, r.width, h);
  }

  PictureFraming moved(Offset by) => _with(center: frame.center + by);

  /// Scaled to [to], keeping the point [on] (0..1 across and down the frame) where it is.
  PictureFraming scaled(double to, {Offset on = const Offset(0.5, 0.5)}) {
    final z = to.clamp(least, most);
    final w = frame.width * scale / z, h = w / aspect;
    final fixed = frame.topLeft + Offset(on.dx * frame.width, on.dy * frame.height);
    return _with(scale: z, center: fixed + Offset((0.5 - on.dx) * w, (0.5 - on.dy) * h));
  }

  PictureFraming shaped(double to) => PictureFraming(image: image, aspect: to, scale: 1, center: frame.center, allowSmaller: allowSmaller);

  PictureFraming _with({double? scale, Offset? center}) => PictureFraming(
      image: image, aspect: aspect, scale: scale ?? this.scale, center: center ?? frame.center, allowSmaller: allowSmaller);

  /// The part of the picture to keep. [keepBelow]: carry on under the frame, as far as the picture
  /// goes, until it's this shape (a background, drawn from its top).
  Rect crop({double? keepBelow}) {
    final r = frame.intersect(Offset.zero & image);
    if (keepBelow == null || keepBelow >= aspect) return r;
    return Rect.fromLTRB(r.left, r.top, r.right, math.min(image.height, r.top + r.width / keepBelow));
  }
}

/// [part] of [image] as a JPEG, at most [maxWidth] wide.
Future<List<int>> cutPicture(ui.Image image, Rect part, {required int maxWidth}) async {
  final w = math.max(1, math.min(maxWidth, part.width.round()));
  final h = math.max(1, (w * part.height / part.width).round());
  final recorder = ui.PictureRecorder();
  final to = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  Canvas(recorder)
    ..drawRect(to, Paint()..color = Colors.black) // (a see-through picture: JPEGs can't be)
    ..drawImageRect(image, part, to, Paint()..filterQuality = FilterQuality.medium);
  final picture = recorder.endRecording();
  final small = await picture.toImage(w, h);
  picture.dispose();
  final jpeg = await imageToJpeg(small, quality: 90);
  if (jpeg == null) throw const FormatException('That picture couldn\'t be saved');
  return jpeg;
}

/// Lets the user move and scale [bytes] under a frame; returns the picture to keep, or null if
/// cancelled. Throws a [FormatException] if it isn't a picture.
///
/// [aspect] is the frame's shape. With [shapes] the user can pick another (Tall, Square, Wide).
/// [background]: a page's background (see the top of this file).
Future<List<int>?> showPictureFramer(
  BuildContext context,
  List<int> bytes, {
  required String title,
  required double aspect,
  bool shapes = false,
  bool allowSmaller = false,
  bool background = false,
  required int maxWidth,
}) async =>
    (await _show(context, bytes,
            title: title, aspect: aspect, shapes: shapes, allowSmaller: allowSmaller, background: background, maxWidth: maxWidth))
        ?.bytes;

/// [showPictureFramer] for a page's background. With [server] (a Jellyfin server's name) there's a
/// "Use it on … too" tick, starting as [send]: then [forServer] is the picture to send there.
Future<({List<int> bytes, List<int>? forServer, bool send})?> showBackgroundFramer(BuildContext context, List<int> bytes,
        {required double aspect, required int maxWidth, String? server, bool send = true}) =>
    _show(context, bytes,
        title: 'Move and scale the background', aspect: aspect, background: true, maxWidth: maxWidth, server: server, send: send);

/// A background sent to a server is at most this wide: its apps show it over a whole screen.
const serverBackgroundWidth = 1920;

Future<({List<int> bytes, List<int>? forServer, bool send})?> _show(
  BuildContext context,
  List<int> bytes, {
  required String title,
  required double aspect,
  bool shapes = false,
  bool allowSmaller = false,
  bool background = false,
  required int maxWidth,
  String? server,
  bool send = false,
}) async {
  final image = await decodePicture(bytes);
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  final got = await showDialog<({PictureFraming at, bool send})>(
    context: context,
    barrierDismissible: false, // (a drag that ends outside shouldn't lose the picture)
    builder: (_) => _Framer(
        image: image, title: title, aspect: aspect, shapes: shapes, allowSmaller: allowSmaller, background: background, server: server, send: send),
  );
  try {
    if (got == null) return null;
    return (
      bytes: await cutPicture(image, got.at.crop(keepBelow: background ? 16 / 9 : null), maxWidth: maxWidth),
      forServer: got.send ? await cutPicture(image, got.at.wideCrop, maxWidth: serverBackgroundWidth) : null,
      send: got.send,
    );
  } finally {
    // The dialog is still fading out with it.
    Future<void>.delayed(const Duration(seconds: 1), image.dispose);
  }
}

class _Framer extends StatefulWidget {
  const _Framer({
    required this.image,
    required this.title,
    required this.aspect,
    required this.shapes,
    required this.allowSmaller,
    required this.background,
    required this.server,
    required this.send,
  });
  final ui.Image image;
  final String title;
  final double aspect;
  final bool shapes, allowSmaller, background, send;
  final String? server;

  @override
  State<_Framer> createState() => _FramerState();
}

class _FramerState extends State<_Framer> {
  late PictureFraming _at = _start;
  double _pinchFrom = 1;
  late bool _send = widget.server != null && widget.send;

  PictureFraming get _start {
    final size = Size(widget.image.width.toDouble(), widget.image.height.toDouble());
    // A background starts at the picture's top, as it always was drawn.
    return PictureFraming(
        image: size, aspect: widget.aspect, allowSmaller: widget.allowSmaller, center: widget.background ? Offset(size.width / 2, 0) : null);
  }

  void _set(PictureFraming to) => setState(() => _at = to);
  void _zoom(double by, {Offset on = const Offset(0.5, 0.5)}) => _set(_at.scaled(_at.scale * by, on: on));

  void _use() => Navigator.of(context).pop((at: _at, send: _send));

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final step = _at.frame.width * 0.02;
    switch (e.logicalKey) {
      // The arrows move the picture, as dragging it does.
      case LogicalKeyboardKey.arrowLeft:
        _set(_at.moved(Offset(step, 0)));
      case LogicalKeyboardKey.arrowRight:
        _set(_at.moved(Offset(-step, 0)));
      case LogicalKeyboardKey.arrowUp:
        _set(_at.moved(Offset(0, step)));
      case LogicalKeyboardKey.arrowDown:
        _set(_at.moved(Offset(0, -step)));
      case LogicalKeyboardKey.equal || LogicalKeyboardKey.add || LogicalKeyboardKey.numpadAdd:
        _zoom(1.1);
      case LogicalKeyboardKey.minus || LogicalKeyboardKey.numpadSubtract:
        _zoom(1 / 1.1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (e is KeyDownEvent) _use();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _viewport() => LayoutBuilder(builder: (context, box) {
        final area = box.biggest;
        final room = Size(math.max(40, area.width - 32), math.max(40, area.height - 32));
        final w = math.min(room.width, room.height * _at.aspect);
        final hole = Rect.fromCenter(center: area.center(Offset.zero), width: w, height: w / _at.aspect);
        Offset on(Offset p) => Offset((p.dx - hole.left) / hole.width, (p.dy - hole.top) / hole.height);
        return Focus(
          autofocus: true,
          onKeyEvent: _key,
          child: Listener(
            onPointerSignal: (e) {
              if (e is PointerScrollEvent && e.scrollDelta.dy != 0) {
                _zoom(math.exp(-e.scrollDelta.dy / 600), on: on(e.localPosition));
              }
            },
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: GestureDetector(
                key: const ValueKey('picture-framer'),
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onScaleStart: (_) => _pinchFrom = _at.scale,
                onScaleUpdate: (d) {
                  var to = _at.moved(-d.focalPointDelta * (_at.frame.width / hole.width));
                  if (d.scale != 1) to = to.scaled(_pinchFrom * d.scale, on: on(d.localFocalPoint));
                  _set(to);
                },
                child: ClipRect(
                  child: CustomPaint(
                    size: area,
                    painter: _FramePainter(widget.image, _at, hole,
                        fade: widget.background ? Theme.of(context).scaffoldBackgroundColor : null,
                        line: Theme.of(context).colorScheme.primary),
                  ),
                ),
              ),
            ),
          ),
        );
      });

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: AppColors.textDim, fontSize: 12);
    final touch = switch (defaultTargetPlatform) { TargetPlatform.android || TargetPlatform.iOS => true, _ => false };
    final help = '${touch ? 'Drag to move it, pinch to scale it.' : 'Drag to move it, scroll to scale it.'}'
        '${widget.background ? ' The page fades into the picture, as shown.' : ''}'
        '${widget.allowSmaller ? ' Where it\'s smaller than the frame, a blurred copy fills the rest.' : ''}';
    // The slider's steps feel even when it works in "times bigger".
    final low = math.log(_at.least), high = math.log(PictureFraming.most);
    final scale = Row(children: [
      IconButton(tooltip: 'Smaller', icon: const Icon(Icons.zoom_out), onPressed: _at.scale > _at.least ? () => _zoom(1 / 1.15) : null),
      Expanded(
        child: Slider(
          key: const ValueKey('picture-framer-scale'),
          min: low,
          max: high,
          value: math.log(_at.scale).clamp(low, high),
          semanticFormatterCallback: (v) => '${(math.exp(v) * 100).round()}%',
          onChanged: (v) => _set(_at.scaled(math.exp(v))),
        ),
      ),
      IconButton(
          tooltip: 'Bigger', icon: const Icon(Icons.zoom_in), onPressed: _at.scale < PictureFraming.most ? () => _zoom(1.15) : null),
    ]);
    final shapes = SegmentedButton<PictureShape>(
      key: const ValueKey('picture-framer-shape'),
      showSelectedIcon: false,
      emptySelectionAllowed: true,
      segments: [for (final s in PictureShape.values) ButtonSegment(value: s, label: Text(s.label))],
      selected: {...PictureShape.values.where((s) => (s.aspect - _at.aspect).abs() < 0.01)},
      onSelectionChanged: (s) {
        if (s.isNotEmpty) _set(_at.shaped(s.first.aspect));
      },
    );
    final server = widget.server;
    final also = server == null
        ? null
        : CheckboxListTile(
            key: const ValueKey('picture-framer-server'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text('Use it on $server too'),
            subtitle: Text('For everyone who uses the server, in Jellyfin and HomeTunes', style: dim),
            value: _send,
            onChanged: (v) => setState(() => _send = v ?? false),
          );
    final buttons = Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 4, children: [
      TextButton(onPressed: () => _set(_start), child: const Text('Start again')),
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      FilledButton(key: const ValueKey('picture-framer-use'), onPressed: _use, child: const Text('Use this')),
    ]);
    final title = Text(widget.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge);
    final window = MediaQuery.sizeOf(context);
    final short = window.height < 520 && window.width > window.height; // a phone on its side
    return Dialog(
      insetPadding: EdgeInsets.all(short || window.width < 600 ? 12 : 32),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960, maxHeight: 720),
        child: Padding(
          padding: EdgeInsets.all(short ? 12 : 20),
          child: short
              ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _viewport()),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 270,
                    child: SingleChildScrollView(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        title,
                        const SizedBox(height: 4),
                        Text(help, style: dim),
                        scale,
                        if (widget.shapes) ...[shapes, const SizedBox(height: 8)],
                        ?also,
                        buttons,
                      ]),
                    ),
                  ),
                ])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  title,
                  const SizedBox(height: 4),
                  Text(help, style: dim),
                  const SizedBox(height: 12),
                  Expanded(child: _viewport()),
                  const SizedBox(height: 8),
                  if (widget.shapes) Center(child: shapes),
                  scale,
                  ?also,
                  buttons,
                ]),
        ),
      ),
    );
  }
}

/// The picture under its frame: what's outside the frame is dimmed.
class _FramePainter extends CustomPainter {
  _FramePainter(this.image, this.at, this.hole, {required this.fade, required this.line});
  final ui.Image image;
  final PictureFraming at;
  final Rect hole;
  final Color? fade;
  final Color line;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & at.image;
    final k = hole.width / at.frame.width;
    final to = Rect.fromLTWH(hole.left - at.frame.left * k, hole.top - at.frame.top * k, whole.width * k, whole.height * k);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF101010));
    canvas.drawImageRect(image, whole, to, paint);
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRect(hole),
        Paint()..color = const Color(0xA6000000));
    if (at.scale < 1) {
      // As PosterPicture draws it.
      canvas
        ..save()
        ..clipRect(hole);
      final cover = PictureFraming(image: at.image, aspect: at.aspect).frame;
      canvas
        ..drawImageRect(image, cover, hole, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18, tileMode: TileMode.clamp))
        ..drawRect(hole, Paint()..color = const Color(0x33000000))
        ..drawImageRect(image, whole, to, paint)
        ..restore();
    }
    final f = fade;
    if (f != null) {
      canvas.drawRect(
          hole,
          Paint()
            ..shader = ui.Gradient.linear(hole.topCenter, hole.bottomCenter, [f.withValues(alpha: 0), f.withValues(alpha: 0.6), f], [0.3, 0.75, 1]));
    }
    canvas.drawRect(
        hole,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = line);
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.at != at || old.hole != hole || old.image != image || old.fade != fade || old.line != line;
}

part of '../comic_reader_screen.dart';

/// One page as a picture for Flutter's image cache (so the pages either side are ready).
@immutable
class ComicPageImage extends ImageProvider<ComicPageImage> {
  const ComicPageImage(this.file, this.page, {this.piece});
  final ComicPages file;
  final int page;

  /// Which piece of a page too tall to draw whole (services/comic_cut.dart); null for the page.
  final int? piece;

  static const widest = 4096;

  @override
  Future<ComicPageImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ComicPageImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1, debugLabel: 'comic page $page');

  static Future<ui.Codec> _load(ComicPageImage key, ImageDecoderCallback decode) async {
    try {
      final n = key.piece, height = key.file.sizeOf(key.page)?.height;
      if (n != null && height != null) {
        final cut = await cutComicPiece(await _sharedPage(key.file, key.page, comicPieces(height).length), height, n);
        final dots = await ui.ImmutableBuffer.fromUint8List(cut.rgba);
        return await ui.ImageDescriptor.raw(dots, width: cut.width, height: cut.height, pixelFormat: ui.PixelFormat.rgba8888).instantiateCodec();
      }
      final bytes = await key.file.page(key.page);
      return await decode(
        await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: (w, h) {
          final k = math.min(1.0, math.min(highestWhole / h, widest / w));
          return k == 1 ? const ui.TargetImageSize() : ui.TargetImageSize(width: (w * k).round(), height: (h * k).round());
        },
      );
    } catch (_) {
      // Not kept as a failure: Try again asks for it again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  /// A page being cut, held until each of its pieces has asked for it: it's fetched and cut once.
  static final _cutting = <(ComicPages, int), (Future<Uint8List>, int)>{};

  static Future<Uint8List> _sharedPage(ComicPages file, int page, int pieces) {
    final (bytes, left) = _cutting[(file, page)] ?? (file.page(page), pieces);
    left > 1 ? _cutting[(file, page)] = (bytes, left - 1) : _cutting.remove((file, page));
    return bytes;
  }

  static void forget(ComicPages file) => _cutting.removeWhere((k, _) => identical(k.$1, file));

  @override
  bool operator ==(Object other) => other is ComicPageImage && identical(other.file, file) && other.page == page && other.piece == piece;
  @override
  int get hashCode => Object.hash(identityHashCode(file), page, piece);
}

/// A page's picture: a spinner until it's there, and a way to try again when it won't come.
class _Picture extends StatefulWidget {
  const _Picture({required this.file, required this.page, this.piece, this.fit = BoxFit.contain, this.alignment = Alignment.center});
  final ComicPages file;
  final int page;
  final int? piece;
  final BoxFit fit;
  final Alignment alignment;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  int _tries = 0;

  @override
  Widget build(BuildContext context) => Image(
        key: ValueKey(_tries),
        image: ComicPageImage(widget.file, widget.page, piece: widget.piece),
        fit: widget.fit,
        alignment: widget.alignment,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        semanticLabel: 'Page ${widget.page + 1}',
        frameBuilder: (_, child, frame, now) =>
            frame != null || now ? child : const Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2))),
        errorBuilder: (_, e, _) => _Message(
          text: e is ComicException ? e.message : 'Page ${widget.page + 1} is damaged and can\'t be shown.',
          actions: [TextButton(onPressed: () => setState(() => _tries++), child: const Text('Try again'))],
        ),
      );
}

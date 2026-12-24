// Very tall comic pages, cut into pieces (24 Dec 2026). Graphics chips draw pictures up to 16,384 px
// high; one in seven of the user's scrolling strips is higher (up to 22,419), and Flutter would
// shrink those to fit, blurring the words. Cut into pieces they're drawn at full sharpness, one under
// another.
//
// Android has a way to read part of a picture (BitmapRegionDecoder, MainActivity's
// "hometunes/comics"); elsewhere the `image` package reads the whole of it in an isolate, once for all
// its pieces.
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

/// A piece's picture: four bytes a dot (red, green, blue, alpha).
typedef ComicPiece = ({int width, int height, Uint8List rgba});

/// Pages up to this high are drawn whole.
const highestWhole = 16000;
const _pieceHeight = 8000;

/// The rows each piece of a page [height] high covers, as (from, how many): one for the usual page.
List<(int, int)> comicPieces(int height) => height <= highestWhole
    ? [(0, height)]
    : [for (var y = 0; y < height; y += _pieceHeight) (y, min(_pieceHeight, height - y))];

const _channel = MethodChannel('hometunes/comics');

/// Piece [n] of the picture file [bytes].
Future<ComicPiece> cutComicPiece(Uint8List bytes, int height, int n) async {
  final (from, rows) = comicPieces(height)[n];
  if (Platform.isAndroid) {
    try {
      final r = await _channel.invokeMapMethod<String, Object>('piece', {'bytes': bytes, 'top': from, 'rows': rows});
      if (r != null) return (width: r['width']! as int, height: r['height']! as int, rgba: r['rgba']! as Uint8List);
    } on PlatformException {
      // A kind of picture Android can't read in parts: the slower way below.
    }
  }
  final all = await (_cut[bytes] ??= Isolate.run(() => _cutAll(bytes)));
  if (n >= all.length) throw const FormatException('not that high');
  return all[n];
}

/// The pieces of pictures being cut, kept as long as their file's bytes are.
final _cut = Expando<Future<List<ComicPiece>>>();

List<ComicPiece> _cutAll(Uint8List bytes) {
  final whole = img.decodeImage(bytes);
  if (whole == null) throw const FormatException('unknown picture');
  final w = whole.width;
  final out = <ComicPiece>[];
  final rgb = whole.numChannels == 3 && whole.format == img.Format.uint8 && !whole.hasPalette ? whole.toUint8List() : null;
  final other = rgb == null ? whole.convert(format: img.Format.uint8, numChannels: 4).toUint8List() : null;
  for (final (from, rows) in comicPieces(whole.height)) {
    if (other != null) {
      out.add((width: w, height: rows, rgba: Uint8List.fromList(Uint8List.sublistView(other, from * w * 4, (from + rows) * w * 4))));
      continue;
    }
    final to = Uint8List(w * rows * 4);
    var a = from * w * 3;
    for (var b = 0; b < to.length; b += 4) {
      to[b] = rgb![a];
      to[b + 1] = rgb[a + 1];
      to[b + 2] = rgb[a + 2];
      to[b + 3] = 255;
      a += 3;
    }
    out.add((width: w, height: rows, rgba: to));
  }
  return out;
}

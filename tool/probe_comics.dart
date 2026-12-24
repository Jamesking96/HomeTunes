// Shows the series, order and extras the Digital Books tab will make from a folder of comics, as it would
// from a Jellyfin Books library over that folder (24 Dec 2026). Reads names only; changes nothing.
//   dart run tool/probe_comics.dart <folder>
import 'dart:io';

import 'package:hometunes/models/comic.dart';
import 'package:hometunes/state/comic_names.dart';
import 'package:path/path.dart' as p;

void main(List<String> args) {
  final root = Directory(args.single);
  final files = [
    for (final f in root.listSync(recursive: true).whereType<File>())
      if (const {'.cbz', '.cbr', '.zip', '.rar'}.contains(p.extension(f.path).toLowerCase())) f.path,
  ];
  final perFolder = <String, int>{};
  for (final f in files) {
    perFolder.update(p.dirname(f), (n) => n + 1, ifAbsent: () => 1);
  }
  final books = <ComicBook>[
    for (final f in files)
      // Jellyfin turns a folder with one book in it into the book itself.
      perFolder[p.dirname(f)] == 1 || p.equals(p.dirname(f), root.path)
          ? comicBook(id: f, file: p.basename(f))
          : comicBook(id: f, file: p.basename(f), folder: p.basename(p.dirname(f)), folderKey: p.dirname(f)),
  ];
  for (final s in groupComics(books)) {
    stdout.writeln('\n${s.name}  (${s.counts})');
    for (final b in s.books) {
      stdout.writeln('   ${b.label}${b.year == null ? '' : '  (${b.year})'}');
    }
    for (final b in s.extras) {
      stdout.writeln('   + ${b.label}${b.year == null ? '' : '  (${b.year})'}');
    }
  }
}

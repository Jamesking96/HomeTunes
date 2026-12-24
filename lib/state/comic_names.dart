// Works out series, numbers and reading order from comic files' names and folders (the Manga tab,
// step 1). Jellyfin gives a flat list of files, so this decides everything the tab shows. Made
// from what's really in the user's library (24 Dec 2026):
//   High_School_Of_The_Deep_Chp-001.cbr                      chapter 1
//   Iron Lantern v01 (2021) (Digital).cbz            volume 1
//   Iron Lantern Embers 001.cbz        another story in the same folder
//   Nightwarden 021 - Season of Salt 00 (1990) (…).cbr          issue 21, not 0
//   57 - The Quiet Ones (1).cbz                             issue 57, after "Nightwarden 056"
//   The Annotated Marlowe.cbr                                no number: an extra
// A folder is a series. Inside it, files are sorted into runs by what comes before their number;
// a run of its own name with [ownSeriesFrom] files or more becomes a series of its own (Embers),
// a shorter one stays with the folder's extras. No Flutter; tested in test/comics_test.dart.
import '../models/comic.dart';

/// What a file's name says.
typedef ComicName = ({String prefix, double? number, ComicUnit? unit, double? volume, String title, int? year});

/// A differently named run this long is a story of its own.
const ownSeriesFrom = 5;

final _ending = RegExp(r'\.(cbz|cbr|cb7|cbt|zip|rar|7z)$', caseSensitive: false);
final _year = RegExp(r'[(\[]((?:19|20)\d\d)[)\]]');
final _brackets = RegExp(r'[(\[{]([^)\]}]*)[)\]}]');
const _num = r'(\d{1,4}(?:\.\d+)?)';
const _vol = r'(?:volume|vol|v)', _chap = r'(?:chapter|chap|chp|ch|c)', _issue = r'(?:issue|no|#)';
final _leading = RegExp('^$_num' r'(?:\s*-\s*|\.\s+)(.+)$');
final _onlyNumber = RegExp('^$_num\$');
final _marked = RegExp('(?<![A-Za-z0-9])(?:($_vol)|($_chap)|($_issue))[\\s.\\-]*$_num(?=\$|[\\s\\-,:(]|c\\d)', caseSensitive: false);
final _chapterNext = RegExp('^[\\s\\-]*$_chap[\\s.\\-]*$_num(?=\$|[\\s\\-,:(])', caseSensitive: false);
final _plain = RegExp('(?<=\\s)$_num(?=\\s*(?:-|:|\\(|\$))');

String _tidy(String s) => s.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[\s\-,:]+|[\s\-,:]+$'), '');

/// Without its ending, underscores and the notes in brackets ("(2021) (Digital)"). A small
/// number in brackets is part of the title ("The Quiet Ones (1)").
String cleanComicName(String file) => _tidy(file
    .replaceFirst(_ending, '')
    .replaceAll('_', ' ')
    .replaceAllMapped(_brackets, (m) => RegExp(r'^\d{1,3}$').hasMatch(m[1]!.trim()) ? m[0]! : ' '));

/// A folder's name as a series' name ("… by Alan Moore CBR" → "… by Alan Moore").
String cleanComicFolder(String folder) {
  final s = _tidy(cleanComicName(folder).replaceFirst(RegExp(r'\s(cbz|cbr|cb7)$', caseSensitive: false), ''));
  return s.isEmpty ? folder : s;
}

bool _looksLikeYear(String n) => RegExp(r'^(19|20)\d\d$').hasMatch(n);

ComicName parseComicName(String file) {
  final yearText = _year.firstMatch(file)?[1];
  final year = yearText == null ? null : int.parse(yearText);
  final name = cleanComicName(file);
  ComicName made(String prefix, String n, ComicUnit unit, String title, {double? volume}) =>
      (prefix: _tidy(prefix), number: double.parse(n), unit: unit, volume: volume, title: _tidy(title), year: year);

  // "57 - The Quiet Ones (1)", or nothing but a number.
  final lead = _leading.firstMatch(name);
  if (lead != null && !_looksLikeYear(lead[1]!)) return made('', lead[1]!, ComicUnit.issue, lead[2]!);
  final only = _onlyNumber.firstMatch(name);
  if (only != null) return made('', only[1]!, ComicUnit.issue, '');

  // The first number that means something: "v01", "Chp-001", or a bare one before a dash or the end.
  final marked = _marked.firstMatch(name);
  final plain = _plain.allMatches(name).where((m) => !_looksLikeYear(m[1]!)).firstOrNull;
  if (marked != null && (plain == null || marked.start <= plain.start)) {
    final before = name.substring(0, marked.start), after = name.substring(marked.end), n = marked[4]!;
    if (marked[1] != null) {
      // "v01 c003": chapter 3, in volume 1.
      final c = _chapterNext.firstMatch(after);
      if (c != null) return made(before, c[1]!, ComicUnit.chapter, after.substring(c.end), volume: double.parse(n));
      return made(before, n, ComicUnit.volume, after);
    }
    return made(before, n, marked[2] != null ? ComicUnit.chapter : ComicUnit.issue, after);
  }
  if (plain != null) return made(name.substring(0, plain.start), plain[1]!, ComicUnit.issue, name.substring(plain.end));
  return (prefix: '', number: null, unit: null, volume: null, title: name.isEmpty ? file : name, year: year);
}

/// A book with what its [file] name says filled in.
ComicBook comicBook({
  required String id,
  required String file,
  String? folder,
  String? folderKey,
  int? year,
  int addedMs = 0,
  String? cover,
  String? overview,
}) {
  final n = parseComicName(file);
  return ComicBook(
    id: id,
    file: file,
    folder: folder,
    folderKey: folderKey,
    year: n.year ?? year,
    addedMs: addedMs,
    cover: cover,
    overview: overview,
    number: n.number,
    unit: n.unit,
    volume: n.volume,
    prefix: n.prefix,
    title: n.title,
  );
}

/// The kept copy of a book ([ComicBook.toJson]); null when it's damaged.
ComicBook? comicBookFromJson(Object? j) {
  if (j is! Map || j['id'] is! String || j['file'] is! String) return null;
  String? text(String k) => j[k] is String ? j[k] as String : null;
  int? whole(String k) => j[k] is int ? j[k] as int : null;
  return comicBook(
    id: j['id'] as String,
    file: j['file'] as String,
    folder: text('folder'),
    folderKey: text('folderKey'),
    year: whole('year'),
    addedMs: whole('addedMs') ?? 0,
    cover: text('cover'),
    overview: text('overview'),
  );
}

/// "The Nightwarden" and "Nightwarden", "High School…" and "Highschool…": the same name.
String _squash(String s) {
  final t = s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), '').trim();
  return t.replaceFirst(RegExp(r'^the\s+'), '').replaceAll(RegExp(r'\s+'), '');
}

final _pieces = RegExp(r'\d+|\D+');

/// "Page 2" before "Page 10", whatever the capitals.
int compareNatural(String a, String b) {
  final x = _pieces.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = _pieces.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final n = BigInt.tryParse(x[i]), m = BigInt.tryParse(y[i]);
    final c = n != null && m != null ? n.compareTo(m) : x[i].compareTo(y[i]);
    if (c != 0) return c;
  }
  return x.length != y.length ? x.length.compareTo(y.length) : a.compareTo(b);
}

/// Volumes, then the chapters after them; each by number.
int _byNumber(ComicBook a, ComicBook b) {
  int rank(ComicBook x) => x.unit == ComicUnit.volume ? 0 : 1;
  final r = rank(a).compareTo(rank(b));
  if (r != 0) return r;
  final n = (a.number ?? 0).compareTo(b.number ?? 0);
  return n != 0 ? n : compareNatural(a.file, b.file);
}

/// Every series in [books], A to Z.
List<ComicSeries> groupComics(Iterable<ComicBook> books) {
  final folders = <String, List<ComicBook>>{};
  final loose = <String, List<ComicBook>>{};
  for (final b in books) {
    if (b.folderKey != null) {
      (folders[b.folderKey!] ??= []).add(b);
    } else {
      // Not in a folder: with others of the same name, or on its own.
      (loose[_squash(b.number == null ? b.title : b.prefix)] ??= []).add(b);
    }
  }
  final out = <ComicSeries>[];
  for (final e in loose.entries) {
    final list = e.value..sort(_byNumber);
    final name = list.first.number == null || list.first.prefix.isEmpty ? cleanComicFolder(list.first.file) : list.first.prefix;
    out.add(ComicSeries(key: 'loose|${e.key}', name: name, books: list));
  }
  for (final e in folders.entries) {
    out.addAll(_folderSeries(e.key, e.value));
  }
  return out..sort((a, b) => compareNatural(_sortName(a.name), _sortName(b.name)));
}

String _sortName(String s) => s.replaceFirst(RegExp(r'^the\s+', caseSensitive: false), '');

List<ComicSeries> _folderSeries(String key, List<ComicBook> books) {
  final folder = cleanComicFolder(books.first.folder ?? books.first.file);
  final runs = <String, List<ComicBook>>{};
  final unnumbered = <ComicBook>[];
  for (final b in books) {
    b.number == null ? unnumbered.add(b) : (runs[_squash(b.prefix)] ??= []).add(b);
  }
  if (runs.isEmpty) {
    return [ComicSeries(key: key, name: folder, books: unnumbered..sort((a, b) => compareNatural(a.file, b.file)))];
  }
  // The folder's own run: the one with its name, else the longest. Bare numbers go with it.
  final names = runs.keys.where((k) => k.isNotEmpty).toList();
  final own = _squash(folder);
  final main = names.contains(own)
      ? own
      : names.isEmpty
          ? ''
          : names.reduce((a, b) => runs[b]!.length > runs[a]!.length ? b : a);
  final numbered = [...?runs[main], if (main.isNotEmpty) ...?runs['']]..sort(_byNumber);
  final extras = [...unnumbered];
  final others = <ComicSeries>[];
  for (final k in names) {
    if (k == main) continue;
    final run = runs[k]!;
    if (run.length >= ownSeriesFrom) {
      others.add(ComicSeries(key: '$key|$k', name: run.first.prefix, books: run..sort(_byNumber)));
    } else {
      // Few enough to stay here, called by their whole name ("Nightwarden Special #1 · …").
      extras.addAll(run.map(_asExtra));
    }
  }
  extras.sort((a, b) => compareNatural(a.file, b.file));
  return [ComicSeries(key: key, name: folder, books: numbered, extras: extras), ...others];
}

ComicBook _asExtra(ComicBook b) => ComicBook(
      id: b.id,
      file: b.file,
      folder: b.folder,
      folderKey: b.folderKey,
      year: b.year,
      addedMs: b.addedMs,
      cover: b.cover,
      overview: b.overview,
      title: b.prefix.isEmpty ? b.label : '${b.prefix} ${b.label}',
    );

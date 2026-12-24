// Manga and comics (the Digital Books tab, step 1, 24 Dec 2026; plan: claude/26_MANGA_AND_COMICS_PLAN.md).
// The user: "For PC and Mobile, I'd like to look at adding mangas, there are some on the Jellyfin
// server we use now". Plain data: one file to read ([ComicBook]) and the series it's in
// ([ComicSeries]). state/comic_names.dart works both out from the files' names and folders.

/// What a comic's number counts.
enum ComicUnit { volume, chapter, issue }

/// One comic file: a volume, a chapter, an issue, or something with no number (an extra).
class ComicBook {
  const ComicBook({
    required this.id,
    required this.file,
    this.folder,
    this.folderKey,
    this.year,
    this.addedMs = 0,
    this.cover,
    this.overview,
    this.number,
    this.unit,
    this.volume,
    this.prefix = '',
    this.title = '',
  });

  /// `jfc:<server entry>:<item>`.
  final String id;

  /// The file's name as it is on the server (or the server's name for it when it won't say).
  final String file;

  /// The folder it's in, and what tells that folder from others; null when it's not in one.
  final String? folder;
  final String? folderKey;
  final int? year;
  final int addedMs;

  /// Its cover, once downloaded onto this device.
  final String? cover;
  final String? overview;

  // ---- read from the name (parseComicName) ----

  /// 3, or 10.5; null for an extra.
  final double? number;
  final ComicUnit? unit;

  /// The volume a chapter is in, when the name says.
  final double? volume;

  /// What comes before the number ("Iron Lantern Embers").
  final String prefix;

  /// What comes after it ("The Doll's House 01"), or the whole name for an extra.
  final String title;

  /// "Volume 3", "Chapter 10.5", "#21"; null for an extra.
  String? get numberLabel {
    final n = number;
    if (n == null) return null;
    final text = comicNumber(n);
    return switch (unit) {
      ComicUnit.volume => 'Volume $text',
      ComicUnit.chapter => 'Chapter $text',
      _ => '#$text',
    };
  }

  /// The line a list shows: "#21 · Season of Salt 00", "Volume 3", "The Annotated Marlowe".
  String get label {
    final n = numberLabel;
    if (n == null) return title;
    return title.isEmpty ? n : '$n · $title';
  }

  ComicBook copyWith({String? cover}) => ComicBook(
        id: id,
        file: file,
        folder: folder,
        folderKey: folderKey,
        year: year,
        addedMs: addedMs,
        cover: cover ?? this.cover,
        overview: overview,
        number: number,
        unit: unit,
        volume: volume,
        prefix: prefix,
        title: title,
      );

  /// What the server said (the rest is read from the name again).
  Map<String, dynamic> toJson() => {
        'id': id,
        'file': file,
        'folder': ?folder,
        'folderKey': ?folderKey,
        'year': ?year,
        if (addedMs != 0) 'addedMs': addedMs,
        'cover': ?cover,
        'overview': ?overview,
      };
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

/// 3 → "3", 10.5 → "10.5".
String comicNumber(double n) => n == n.roundToDouble() ? '${n.round()}' : '$n';

/// The books that belong together, in reading order.
class ComicSeries {
  const ComicSeries({required this.key, required this.name, required this.books, this.extras = const []});

  /// Stays the same between reads (favourites are kept by it).
  final String key;
  final String name;

  /// The numbered ones, first to last (every one, for a series with no numbers).
  final List<ComicBook> books;

  /// Specials and one-offs in the same folder, after the rest.
  final List<ComicBook> extras;

  List<ComicBook> get all => [...books, ...extras];

  /// The book after [b] in reading order (none after the last one, or after an extra).
  ComicBook? after(ComicBook b) => _beside(b, 1);
  ComicBook? before(ComicBook b) => _beside(b, -1);
  ComicBook? _beside(ComicBook b, int by) {
    final i = books.indexWhere((x) => x.id == b.id);
    return i < 0 || i + by < 0 || i + by >= books.length ? null : books[i + by];
  }

  /// The cover shown for the series: the first one there is, in reading order.
  String? get cover {
    for (final b in books) {
      if (b.cover != null) return b.cover;
    }
    for (final b in extras) {
      if (b.cover != null) return b.cover;
    }
    return null;
  }

  int get addedMs => all.fold(0, (m, b) => b.addedMs > m ? b.addedMs : m);

  /// "13 volumes", "56 issues · 4 extras".
  String get counts {
    String many(int n, String one) => '$n $one${n == 1 ? '' : 's'}';
    final units = {for (final b in books) b.unit};
    final noun = units.length != 1
        ? 'book'
        : switch (units.first) {
            ComicUnit.volume => 'volume',
            ComicUnit.chapter => 'chapter',
            ComicUnit.issue => 'issue',
            null => 'book',
          };
    return [many(books.length, noun), if (extras.isNotEmpty) many(extras.length, 'extra')].join(' · ');
  }
}

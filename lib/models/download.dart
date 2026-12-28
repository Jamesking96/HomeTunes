// Downloads (0.2.3, step 3 of the Servers & Downloads plan): the shapes kept in downloads.json.
//
// A DownloadEntry is one song (or audiobook file) or one video from a server that the user asked
// to have on this device, with how far its download has got. A KeepOffline is an album, playlist,
// Liked Songs, audiobook, collection or season the user asked to keep offline: whatever is in it
// now and later is downloaded by itself. DownloadQuality is the copy chosen: the original file, or
// a smaller one the server converts (a picture height for videos, a bitrate for music).
//
// The state machine (queued → running ↔ paused → done, or failed / noRoom) is run by
// state/downloads_model.dart; only these values are saved (a download that was running when the
// app closed is put back as queued).

/// Which copy to download.
class DownloadQuality {
  /// For a video: the tallest picture (1080, 720, 480). For music: the bitrate in kbit/s (320,
  /// 192, 128). Null for the original file.
  final int? limit;
  final bool video;
  const DownloadQuality.original({this.video = false}) : limit = null;
  const DownloadQuality.videoHeight(int height)
      : limit = height,
        video = true;
  const DownloadQuality.audioBitrate(int kbps)
      : limit = kbps,
        video = false;

  bool get isOriginal => limit == null;

  /// "Original file", "720p", "192 kbit/s".
  String get label => isOriginal ? 'Original file' : (video ? '${limit}p' : '$limit kbit/s');

  /// Saved as "original", "v720" or "a192".
  String get code => isOriginal ? 'original' : '${video ? 'v' : 'a'}$limit';

  static DownloadQuality parse(Object? code, {bool video = false}) {
    if (code is! String || code == 'original') return DownloadQuality.original(video: video);
    final n = int.tryParse(code.substring(1));
    if (n == null || n <= 0) return DownloadQuality.original(video: video);
    return code.startsWith('v') ? DownloadQuality.videoHeight(n) : DownloadQuality.audioBitrate(n);
  }

  /// The smaller copies offered.
  static const videoHeights = [1080, 720, 480];
  static const audioBitrates = [320, 192, 128];

  /// About how big a copy of [length] is, in bytes (for the space limit before the real size is
  /// known). [originalBytes] when the server said. [sourceHeight]: the video's own picture height,
  /// when known.
  int estimate(Duration length, {int? originalBytes, int? sourceHeight}) {
    if (isOriginal) {
      return originalBytes ?? (length.inSeconds * (video ? 1000000 : 40000));
    }
    if (!video) return length.inSeconds * limit! * 1000 ~/ 8;
    // The most the server is allowed for this height.
    final cap = switch (limit!) { >= 1080 => 10000000, >= 720 => 4000000, _ => 1500000 };
    var bitsPerSecond = cap;
    // 0.2.7: a copy is never taller than the video itself, and the server's encoder uses what the
    // picture needs, not the most it's allowed (The Lion King, 608×368: "about 2.8 GB" offered for
    // 720p, ~450 MB arrived, about 490 kbit/s). With the height known, a typical rate for the
    // height the copy will really be.
    if (sourceHeight != null && sourceHeight > 0) {
      final h = sourceHeight < limit! ? sourceHeight : limit!;
      final typical = (5000000 * (h / 1080) * (h / 1080)).round();
      bitsPerSecond = typical < 300000 ? 300000 : (typical > cap ? cap : typical);
    }
    return length.inSeconds * (bitsPerSecond + 192000) ~/ 8;
  }

  @override
  bool operator ==(Object other) => other is DownloadQuality && other.code == code && other.video == video;

  @override
  int get hashCode => Object.hash(code, video);
}

enum DownloadKind {
  song,
  video,

  /// A volume, chapter or issue from Digital Books (0.2.38).
  comic,
}

/// Why it was downloaded.
enum DownloadOrigin {
  /// The user chose Download.
  manual,

  /// It's in something kept offline.
  keep,

  /// An episode downloaded ahead while watching the one before (removed once watched).
  ahead,

  /// A temporary copy (0.2.4, step 4): saved while it streamed, so it replays without the
  /// server, and cleared away some days after it's finished (Settings › Downloads › Temporary
  /// copies). Keep turns it into a normal download.
  temporary,
}

enum DownloadState {
  /// Waiting its turn (or for Wi-Fi).
  queued,
  running,
  paused,

  /// Couldn't be downloaded; [DownloadEntry.error] says why. Retry tries again.
  failed,

  /// Waiting because the space for downloads is full.
  noRoom,

  /// On this device.
  done,
}

/// One song, audiobook file or video to have on this device.
class DownloadEntry {
  /// The song's or video's id (`server:…` or `jf:<server>:<item>`).
  final String id;
  final DownloadKind kind;
  final String title;

  /// "Artist · Album", "Silo · S1 E2", a comic's series.
  final String subtitle;
  final DownloadQuality quality;
  final DownloadOrigin origin;
  final DownloadState state;

  /// Where the file is (once done), and its subtitle files (videos), absolute paths.
  final String? file;
  final List<String> subtitles;

  /// Its size once done (or so far), and the expected size if known.
  final int bytes;
  final int? expected;

  /// 0–1 while downloading.
  final double progress;
  final String? error;
  final int addedMs;
  final int? doneMs;

  /// Is it an audiobook file (for the Downloads page's groups).
  final bool book;

  /// A temporary copy: when it was finished (watched to the end, played through, or its book
  /// finished), from which its days before it's cleared away count. Null while not finished.
  final int? finishedMs;

  const DownloadEntry({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle = '',
    required this.quality,
    this.origin = DownloadOrigin.manual,
    this.state = DownloadState.queued,
    this.file,
    this.subtitles = const [],
    this.bytes = 0,
    this.expected,
    this.progress = 0,
    this.error,
    required this.addedMs,
    this.doneMs,
    this.book = false,
    this.finishedMs,
  });

  bool get isDone => state == DownloadState.done;

  /// A temporary copy (step 4), not a download asked for.
  bool get isTemporary => origin == DownloadOrigin.temporary;

  /// Not finished, and not given up on.
  bool get isWaiting => state == DownloadState.queued || state == DownloadState.running || state == DownloadState.paused;

  DownloadEntry copyWith({
    DownloadState? state,
    String? file,
    List<String>? subtitles,
    int? bytes,
    int? expected,
    double? progress,
    String? error,
    bool clearError = false,
    int? doneMs,
    DownloadOrigin? origin,
    DownloadQuality? quality,
    String? title,
    String? subtitle,
    int? finishedMs,
    bool clearFinished = false,
  }) =>
      DownloadEntry(
        id: id,
        kind: kind,
        title: title ?? this.title,
        subtitle: subtitle ?? this.subtitle,
        quality: quality ?? this.quality,
        origin: origin ?? this.origin,
        state: state ?? this.state,
        file: file ?? this.file,
        subtitles: subtitles ?? this.subtitles,
        bytes: bytes ?? this.bytes,
        expected: expected ?? this.expected,
        progress: progress ?? this.progress,
        error: clearError ? null : (error ?? this.error),
        addedMs: addedMs,
        doneMs: doneMs ?? this.doneMs,
        book: book,
        finishedMs: clearFinished ? null : (finishedMs ?? this.finishedMs),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        if (subtitle.isNotEmpty) 'subtitle': subtitle,
        'quality': quality.code,
        if (origin != DownloadOrigin.manual) 'origin': origin.name,
        // A download that was running is picked up again as waiting.
        'state': (state == DownloadState.running ? DownloadState.queued : state).name,
        if (file != null) 'file': file,
        if (subtitles.isNotEmpty) 'subtitles': subtitles,
        if (bytes > 0) 'bytes': bytes,
        if (expected != null) 'expected': expected,
        if (error != null) 'error': error,
        'addedMs': addedMs,
        if (doneMs != null) 'doneMs': doneMs,
        if (book) 'book': true,
        if (finishedMs != null) 'finishedMs': finishedMs,
      };

  static DownloadEntry? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    final kind = DownloadKind.values.asNameMap()[j['kind']] ?? DownloadKind.song;
    return DownloadEntry(
      id: j['id'] as String,
      kind: kind,
      title: (j['title'] as String?) ?? '',
      subtitle: (j['subtitle'] as String?) ?? '',
      quality: DownloadQuality.parse(j['quality'], video: kind == DownloadKind.video),
      origin: DownloadOrigin.values.asNameMap()[j['origin']] ?? DownloadOrigin.manual,
      state: DownloadState.values.asNameMap()[j['state']] ?? DownloadState.queued,
      file: j['file'] as String?,
      subtitles: [for (final s in (j['subtitles'] is List ? j['subtitles'] as List : const [])) if (s is String) s],
      bytes: j['bytes'] is int ? j['bytes'] as int : 0,
      expected: j['expected'] is int ? j['expected'] as int : null,
      error: j['error'] as String?,
      addedMs: j['addedMs'] is int ? j['addedMs'] as int : 0,
      doneMs: j['doneMs'] as int?,
      book: j['book'] == true,
      finishedMs: j['finishedMs'] is int ? j['finishedMs'] as int : null,
    );
  }
}

/// What can be kept offline.
enum KeepKind {
  album('Album'),
  playlist('Playlist'),
  liked('Liked Songs'),
  book('Audiobook'),
  collection('Collection'),
  season('Season'),
  comic('Digital Books series');

  final String label;
  const KeepKind(this.label);
}

/// Something kept offline: everything in it is downloaded, now and as more is added.
class KeepOffline {
  final KeepKind kind;

  /// An album's key, a playlist's id, a book's id, a collection's key, or for a season
  /// `<collection key>|<season heading>` ("silo|Season 1"), or a comic series' key. Empty for Liked
  /// Songs.
  final String key;

  /// The name shown ("Silo · Season 1").
  final String label;
  final DownloadQuality quality;
  const KeepOffline(this.kind, this.key, this.label, this.quality);

  /// Unique per thing kept.
  String get id => '${kind.name}:$key';

  Map<String, dynamic> toJson() => {'kind': kind.name, 'key': key, 'label': label, 'quality': quality.code};

  static KeepOffline? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = KeepKind.values.asNameMap()[j['kind']];
    if (kind == null || j['key'] is! String) return null;
    final video = kind == KeepKind.collection || kind == KeepKind.season;
    return KeepOffline(kind, j['key'] as String, (j['label'] as String?) ?? kind.label,
        DownloadQuality.parse(j['quality'], video: video));
  }
}

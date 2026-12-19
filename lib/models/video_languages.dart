// The sound and subtitle languages inside a video (19 Dec 2026, Part 9 step 2).
//
// The user: "Add a section on the details page of medias like shows to also list languages we have
// for the stream alongside what subtitles we have." A video's own tracks are kept here once they're
// known: from the server's list of streams (Jellyfin), or by looking inside a file from a folder once
// in the background (VideoLibraryModel, while making thumbnails). Subtitle files beside a video and a
// server's subtitles are kept in VideoItem.subtitles as before; [subtitles] here are only the ones
// inside a file from a folder (the server's are all in VideoItem.subtitles already).
//
// Saved in videos.json as `langs`: {"s": [sound tracks], "t": [subtitle tracks]}, each track as short
// keys so ~11,000 videos stay small. A video without `langs` hasn't been looked at yet; one with an
// empty list has been looked at and has none of that kind.

/// One sound or subtitle track.
class LangTrack {
  /// The language as the file or server gives it ("eng", "en", "jpn"), or null when it doesn't say.
  final String? language;

  /// The track's own name ("Commentary", "Signs & Songs"), if it has one.
  final String? title;

  /// Sound: how many channels (2 = stereo, 6 = 5.1).
  final int? channels;

  /// Subtitles: only for the parts in another language; for people who can't hear (SDH).
  final bool forced;
  final bool sdh;

  /// The track the video plays unless told otherwise.
  final bool isDefault;

  const LangTrack({
    this.language,
    this.title,
    this.channels,
    this.forced = false,
    this.sdh = false,
    this.isDefault = false,
  });

  Map<String, dynamic> toJson() => {
        if (language != null) 'l': language,
        if (title != null) 'n': title,
        if (channels != null) 'c': channels,
        if (forced) 'f': 1,
        if (sdh) 'h': 1,
        if (isDefault) 'd': 1,
      };

  static LangTrack? fromJson(Object? j) {
    if (j is! Map) return null;
    String? s(String k) => j[k] is String && (j[k] as String).trim().isNotEmpty ? (j[k] as String).trim() : null;
    return LangTrack(
      language: s('l'),
      title: s('n'),
      channels: j['c'] is int ? j['c'] as int : null,
      forced: j['f'] == 1,
      sdh: j['h'] == 1,
      isDefault: j['d'] == 1,
    );
  }

  /// "eng" and "en" as one language (lower case, two-letter codes turned into three).
  String? get languageKey => normaliseLanguage(language);

  @override
  bool operator ==(Object other) =>
      other is LangTrack &&
      other.language == language &&
      other.title == title &&
      other.channels == channels &&
      other.forced == forced &&
      other.sdh == sdh &&
      other.isDefault == isDefault;

  @override
  int get hashCode => Object.hash(language, title, channels, forced, sdh, isDefault);
}

/// The sound and subtitle tracks inside one video.
class VideoLanguages {
  final List<LangTrack> sound;
  final List<LangTrack> subtitles;
  const VideoLanguages({this.sound = const [], this.subtitles = const []});

  Map<String, dynamic> toJson() => {
        's': [for (final t in sound) t.toJson()],
        't': [for (final t in subtitles) t.toJson()],
      };

  static VideoLanguages? fromJson(Object? j) {
    if (j is! Map) return null;
    List<LangTrack> list(Object? x) => [
          if (x is List)
            for (final t in x) ?LangTrack.fromJson(t),
        ];
    return VideoLanguages(sound: list(j['s']), subtitles: list(j['t']));
  }
}

/// Two-letter language codes as three ("en" → "eng"), so a file saying "en" and another "eng"
/// count as one language. Unknown codes and words are kept as they are, in lower case.
String? normaliseLanguage(String? code) {
  final c = code?.trim().toLowerCase();
  if (c == null || c.isEmpty || c == 'und' || c == 'unknown') return null;
  return _twoToThree[c] ?? _sameLanguage[c] ?? c;
}

// ISO 639-1 → 639-2 for the languages people are likely to have.
const _twoToThree = {
  'en': 'eng', 'ja': 'jpn', 'es': 'spa', 'fr': 'fre', 'de': 'ger', 'it': 'ita', 'pt': 'por', 'ru': 'rus',
  'zh': 'chi', 'ko': 'kor', 'ar': 'ara', 'hi': 'hin', 'nl': 'dut', 'sv': 'swe', 'no': 'nor', 'nb': 'nor',
  'da': 'dan', 'fi': 'fin', 'pl': 'pol', 'tr': 'tur', 'el': 'gre', 'he': 'heb', 'th': 'tha', 'vi': 'vie',
  'id': 'ind', 'hu': 'hun', 'cs': 'cze', 'uk': 'ukr', 'ro': 'rum', 'bg': 'bul', 'hr': 'hrv', 'sk': 'slo',
};

// The two ISO 639-2 spellings of the same language (bibliographic / terminology).
const _sameLanguage = {
  'fra': 'fre', 'deu': 'ger', 'nld': 'dut', 'zho': 'chi', 'ell': 'gre', 'ces': 'cze', 'ron': 'rum', 'slk': 'slo',
  'nob': 'nor',
};

// The sound and subtitle languages of a film or a show, in plain words (19 Dec 2026, Part 9 step 2).
//
// The user: "Add a section on the details page of medias like shows to also list languages we have
// for the stream alongside what subtitles we have." [languagesIn] gathers every video's sound tracks
// (VideoItem.languages) and subtitles (the ones inside a file from a folder, subtitle files beside it,
// and a server's subtitles) into one list each: "English (5.1)", "Japanese"; "English", "English (SDH)",
// "Polish". Each says where it is (inside the video, a separate file) and how many of the videos have
// it, so a show's page can say "Polish – 8 of 24 episodes". The Videos tab's Sound language filter uses
// [soundLanguageNames] for each video.
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import '../services/video_names.dart' show subtitleLabel;
import 'server_videos.dart' show serverSubtitleInfo;
import 'video_tracks.dart' show languageName, languageCodeFor;

/// One language in the list.
class LanguageLine {
  /// "English", "English (SDH)", "English (forced)", "Japanese – Commentary".
  final String name;

  /// The language on its own ("English"), for filters and ordering.
  final String language;

  /// Sound: the most channels any video has it in ("5.1"), or null for stereo / not known.
  final String? channels;

  /// Subtitles: inside the video, a separate file, or both (on different videos or the same one).
  final bool inFile;
  final bool separate;

  /// How many of the videos have it.
  final int count;

  const LanguageLine({
    required this.name,
    required this.language,
    this.channels,
    this.inFile = false,
    this.separate = false,
    required this.count,
  });

  /// "English (5.1)" for sound with more than two channels, else [name].
  String get label => channels == null ? name : '$name ($channels)';
}

/// What [languagesIn] found.
class LanguageSummary {
  final List<LanguageLine> sound;
  final List<LanguageLine> subtitles;

  /// How many videos were counted: the ones whose languages are known (or that have subtitles).
  final int counted;

  /// Videos still being looked inside (their languages aren't known yet).
  final int waiting;
  const LanguageSummary({this.sound = const [], this.subtitles = const [], this.counted = 0, this.waiting = 0});

  bool get isEmpty => sound.isEmpty && subtitles.isEmpty;
}

/// A language's name for a code the file or server gives ("eng" → "English", "jpn" → "Japanese").
/// Unknown codes are shown in capitals; no code at all is "Unknown language".
String languageLabel(String? code) {
  final c = normaliseLanguage(code);
  if (c == null) return 'Unknown language';
  return languageName(c) ?? languageName(code) ?? _extraNames[c] ?? c.toUpperCase();
}

const _extraNames = {
  'ukr': 'Ukrainian', 'rum': 'Romanian', 'bul': 'Bulgarian', 'hrv': 'Croatian', 'slo': 'Slovak', 'srp': 'Serbian',
  'cat': 'Catalan', 'baq': 'Basque', 'glg': 'Galician', 'ice': 'Icelandic', 'est': 'Estonian', 'lav': 'Latvian',
  'lit': 'Lithuanian', 'slv': 'Slovenian', 'tam': 'Tamil', 'tel': 'Telugu', 'may': 'Malay', 'fil': 'Filipino',
  'tgl': 'Tagalog', 'per': 'Persian', 'fas': 'Persian', 'urd': 'Urdu', 'ben': 'Bengali',
};

/// "Stereo" is left out; 6 → "5.1", 8 → "7.1", 1 → "Mono".
String? channelsLabel(int? channels) => switch (channels) {
      null || 2 => null,
      1 => 'Mono',
      6 => '5.1',
      8 => '7.1',
      final n => '$n channels',
    };

/// Every sound language of one video, as names ("English", "Japanese"), for the Sound language filter.
List<String> soundLanguageNames(VideoItem v) =>
    {for (final t in v.languages?.sound ?? const <LangTrack>[]) languageLabel(t.language)}.toList();

/// The sound and subtitle languages across [videos] (a film's parts, a show's or a season's episodes).
LanguageSummary languagesIn(Iterable<VideoItem> videos) {
  final sound = <String, _Gather>{};
  final subs = <String, _Gather>{};
  var counted = 0, waiting = 0;
  for (final v in videos) {
    final langs = v.languages;
    // A server video always has its subtitles listed; a file from a folder only once looked inside.
    final known = langs != null;
    if (!known && v.subtitles.isEmpty) {
      waiting++;
      continue;
    }
    if (!known) waiting++;
    counted++;

    final seenSound = <String>{};
    for (final t in langs?.sound ?? const <LangTrack>[]) {
      final language = languageLabel(t.language);
      final name = _isCommentary(t.title) ? '$language – Commentary' : language;
      final g = sound.putIfAbsent(name, () => _Gather(name, language));
      if ((t.channels ?? 0) > (g.channels ?? 0)) g.channels = t.channels;
      if (seenSound.add(name)) g.count++;
    }

    final seenSubs = <String>{};
    void sub(String? code, {required bool forced, required bool sdh, required bool inFile}) {
      final language = languageLabel(code);
      final name = forced ? '$language (forced)' : sdh ? '$language (SDH)' : language;
      final g = subs.putIfAbsent(name, () => _Gather(name, language));
      if (inFile) {
        g.inFile = true;
      } else {
        g.separate = true;
      }
      if (seenSubs.add(name)) g.count++;
    }

    for (final t in langs?.subtitles ?? const <LangTrack>[]) {
      sub(t.language, forced: t.forced, sdh: t.sdh, inFile: true);
    }
    for (final s in v.subtitles) {
      if (s.startsWith('jfsub:')) {
        final info = serverSubtitleInfo(s);
        if (info == null) continue;
        final words = info.label.toLowerCase();
        sub(info.language ?? languageCodeFor(info.label),
            forced: info.forced || words.contains('forced'),
            sdh: info.sdh || RegExp(r'\b(sdh|cc|hearing)\b').hasMatch(words),
            inFile: info.embedded);
      } else {
        final f = subtitleFileTrack(s, v.path);
        sub(f.language, forced: f.forced, sdh: f.sdh, inFile: false);
      }
    }
  }

  List<LanguageLine> lines(Map<String, _Gather> m) {
    final list = [
      for (final g in m.values)
        LanguageLine(
          name: g.name,
          language: g.language,
          channels: channelsLabel(g.channels),
          inFile: g.inFile,
          separate: g.separate,
          count: g.count,
        ),
    ];
    // Most videos first, then A–Z; "Unknown language" last.
    list.sort((a, b) {
      final ua = a.language == 'Unknown language', ub = b.language == 'Unknown language';
      if (ua != ub) return ua ? 1 : -1;
      final c = b.count.compareTo(a.count);
      return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return list;
  }

  return LanguageSummary(sound: lines(sound), subtitles: lines(subs), counted: counted, waiting: waiting);
}

/// The language and kind of a subtitle file beside a video, from its name: "Film.en.srt",
/// "Film.en.sdh.srt", "Film.en.forced.srt", "3_English.srt".
LangTrack subtitleFileTrack(String subtitlePath, String videoPath) {
  final label = subtitleLabel(subtitlePath, videoPath);
  final words = label.toLowerCase().split(RegExp(r'[\s\-\[\]()]+')).where((w) => w.isNotEmpty).toList();
  String? language;
  for (final w in words) {
    final n = normaliseLanguage(w);
    if (n != null && (languageName(n) != null || _extraNames.containsKey(n))) {
      language = n;
      break;
    }
  }
  language ??= languageCodeFor(label) ?? languageCodeFor(p.basenameWithoutExtension(subtitlePath));
  return LangTrack(
    language: language,
    forced: words.contains('forced'),
    sdh: words.any((w) => w == 'sdh' || w == 'cc'),
  );
}

bool _isCommentary(String? title) => title != null && title.toLowerCase().contains('commentary');

class _Gather {
  final String name;
  final String language;
  int count = 0;
  int? channels;
  bool inFile = false;
  bool separate = false;
  _Gather(this.name, this.language);
}

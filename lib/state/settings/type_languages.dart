// Language choices per type of video (19 Dec 2026, Part 9 step 2).
//
// The user picked "Language choices per type" from the streaming-services list, saying it "should
// always be an added option to the other settings for subtitles and audio". So Settings › Videos ›
// Languages has, for Anime, TV and Films, a sound language and what to do about subtitles. They
// only fill a gap: a choice made in a show's own Audio & subtitles (remembered for the collection)
// still comes first, and a language a video hasn't got leaves its own default as it was.
// VideoSession._setUpTracks uses [pickSound] and [pickSubtitles].
import '../../models/video_languages.dart' show normaliseLanguage;

/// What to do about subtitles when a collection has no choice of its own.
enum SubtitleWant {
  /// Whatever the video turns on by itself.
  asIs('As the video has them'),

  /// None.
  off('Off'),

  /// Only "forced" ones (signs and lines in another language), else none.
  forcedOnly('Forced ones only'),

  /// A language (see [TypeLanguages.subtitleLanguage]).
  language('In a language');

  const SubtitleWant(this.label);
  final String label;

  static SubtitleWant named(Object? name) => name is String ? values.asNameMap()[name] ?? asIs : asIs;
}

/// One type's choices. All "as the video has them" by default.
class TypeLanguages {
  /// The sound language to pick ("jpn"), or null for the video's own default.
  final String? sound;
  final SubtitleWant subtitles;

  /// With [SubtitleWant.language]: which ("eng").
  final String? subtitleLanguage;

  const TypeLanguages({this.sound, this.subtitles = SubtitleWant.asIs, this.subtitleLanguage});

  static const asIs = TypeLanguages();

  bool get isAsIs => sound == null && subtitles == SubtitleWant.asIs;

  Map<String, dynamic> toJson() => {
        if (sound != null) 'sound': sound,
        if (subtitles != SubtitleWant.asIs) 'subtitles': subtitles.name,
        if (subtitles == SubtitleWant.language && subtitleLanguage != null) 'subtitleLanguage': subtitleLanguage,
      };

  static TypeLanguages fromJson(Object? j) {
    if (j is! Map) return asIs;
    final want = SubtitleWant.named(j['subtitles']);
    final lang = j['subtitleLanguage'] is String ? j['subtitleLanguage'] as String : null;
    return TypeLanguages(
      sound: j['sound'] is String ? j['sound'] as String : null,
      // "In a language" without a language is the same as leaving it.
      subtitles: want == SubtitleWant.language && lang == null ? SubtitleWant.asIs : want,
      subtitleLanguage: want == SubtitleWant.language ? lang : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TypeLanguages && other.sound == sound && other.subtitles == subtitles && other.subtitleLanguage == subtitleLanguage;

  @override
  int get hashCode => Object.hash(sound, subtitles, subtitleLanguage);
}

/// The types that have language choices, in the order Settings lists them.
const languageTypes = ['Anime', 'TV', 'Films'];

/// The languages offered in Settings (most likely first), as codes.
const offeredLanguages = [
  'eng', 'jpn', 'spa', 'fre', 'ger', 'ita', 'por', 'pol', 'dut', 'swe', 'nor', 'dan', 'fin', 'rus', 'kor', 'chi',
  'hin', 'ara', 'tur', 'gre', 'heb', 'tha', 'vie', 'ind', 'hun', 'cze', 'ukr',
];

bool _sameLanguage(String? a, String? b) {
  final x = normaliseLanguage(a), y = normaliseLanguage(b);
  return x != null && x == y;
}

/// Subtitles meant only for signs and lines in another language, by their name.
bool looksForced(String? title) {
  final t = title?.toLowerCase() ?? '';
  return t.contains('forced') || t.contains('signs');
}

/// Subtitles for people who can't hear, by their name.
bool looksSdh(String? title) => RegExp(r'\b(sdh|cc|hearing)\b').hasMatch(title?.toLowerCase() ?? '');

/// The sound track to play for [want]: the first in its language. Null: leave the video's own.
T? pickSound<T>(List<T> tracks, TypeLanguages want, {required String? Function(T) language, String? Function(T)? title}) {
  final code = want.sound;
  if (code == null) return null;
  final inLanguage = [for (final t in tracks) if (_sameLanguage(language(t), code)) t];
  if (inLanguage.isEmpty) return null;
  // A commentary is never the one to start with.
  for (final t in inLanguage) {
    if (!(title?.call(t)?.toLowerCase().contains('commentary') ?? false)) return t;
  }
  return inLanguage.first;
}

/// What [pickSubtitles] decided.
sealed class SubtitlePick<T> {
  const SubtitlePick();
}

/// Leave the video's own choice.
class KeepSubtitles<T> extends SubtitlePick<T> {
  const KeepSubtitles();
}

/// Turn subtitles off.
class NoSubtitles<T> extends SubtitlePick<T> {
  const NoSubtitles();
}

/// Turn these on.
class UseSubtitles<T> extends SubtitlePick<T> {
  const UseSubtitles(this.track);
  final T track;
}

/// The subtitles for [want] among [tracks] (the file's own and the ones added from files and the
/// server). [soundLanguage] is the language now heard, for "only forced ones".
SubtitlePick<T> pickSubtitles<T>(
  List<T> tracks,
  TypeLanguages want, {
  required String? Function(T) language,
  required String? Function(T) title,
  bool Function(T)? forced,
  String? soundLanguage,
}) {
  bool isForced(T t) => (forced?.call(t) ?? false) || looksForced(title(t));
  switch (want.subtitles) {
    case SubtitleWant.asIs:
      return KeepSubtitles<T>();
    case SubtitleWant.off:
      return NoSubtitles<T>();
    case SubtitleWant.forcedOnly:
      final all = [for (final t in tracks) if (isForced(t)) t];
      final heard = [for (final t in all) if (soundLanguage != null && _sameLanguage(language(t), soundLanguage)) t];
      final pick = heard.firstOrNull ?? all.firstOrNull;
      return pick == null ? NoSubtitles<T>() : UseSubtitles<T>(pick);
    case SubtitleWant.language:
      final inLanguage = [for (final t in tracks) if (_sameLanguage(language(t), want.subtitleLanguage)) t];
      if (inLanguage.isEmpty) return KeepSubtitles<T>();
      // Full subtitles first: not forced, not SDH; then SDH; forced ones last.
      int rank(T t) => isForced(t) ? 2 : (looksSdh(title(t)) ? 1 : 0);
      for (final r in [0, 1, 2]) {
        for (final t in inLanguage) {
          if (rank(t) == r) return UseSubtitles<T>(t);
        }
      }
      return UseSubtitles<T>(inLanguage.first);
  }
}

// Sound and subtitle languages (19 Dec 2026, Part 9 step 2): kept with each video
// (models/video_languages.dart), read from a Jellyfin item's streams (server_videos.dart), gathered
// for a film or a show (state/video_languages_summary.dart) and shown on its page
// (ui/widgets/video_languages_ui.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/jellyfin_client.dart' show JellyfinView;
import 'package:hometunes/services/video_probe.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/settings/type_languages.dart';
import 'package:hometunes/state/video_types.dart';
import 'package:hometunes/state/video_languages_summary.dart';
import 'package:hometunes/ui/widgets/video_languages_ui.dart';

VideoItem _video(String name, {VideoLanguages? langs, List<String> subs = const [], int? episode}) => VideoItem(
      id: 'video:$name',
      path: 'D:\\Shows\\Show\\$name.mkv',
      title: name,
      collection: 'Show',
      season: episode == null ? null : 1,
      episode: episode,
      subtitles: subs,
      languages: langs,
    );

void main() {
  test('languages are saved with a video and read back; other copies keep them', () {
    const langs = VideoLanguages(
      sound: [LangTrack(language: 'eng', channels: 6, isDefault: true), LangTrack(language: 'jpn', title: 'Commentary')],
      subtitles: [LangTrack(language: 'eng', sdh: true), LangTrack(language: 'eng', forced: true)],
    );
    final v = _video('a', langs: langs);
    final back = VideoItem.fromJson(v.toJson());
    expect(back.languages!.sound, langs.sound);
    expect(back.languages!.subtitles, langs.subtitles);
    // Not looked at yet: no `langs` saved, null when read.
    expect(_video('b').toJson().containsKey('langs'), isFalse);
    expect(VideoItem.fromJson(_video('b').toJson()).languages, isNull);
    // Looked at, none inside: saved as empty lists, not "not looked at".
    expect(VideoItem.fromJson(_video('c', langs: const VideoLanguages()).toJson()).languages, isNotNull);
    // Other copies keep them.
    expect(v.copyWith(thumb: 'x.jpg').languages, same(langs));
    expect(v.withSpecial('OVA').languages, same(langs));
    expect(v.withInfo(null).languages, same(langs));
    expect(_video('d').withLanguages(langs).languages, same(langs));
  });

  test('language codes: two-letter and both three-letter spellings are one language', () {
    expect(normaliseLanguage('en'), 'eng');
    expect(normaliseLanguage('ENG'), 'eng');
    expect(normaliseLanguage('deu'), normaliseLanguage('ger'));
    expect(normaliseLanguage('und'), isNull);
    expect(normaliseLanguage(''), isNull);
    expect(languageLabel('ja'), 'Japanese');
    expect(languageLabel('pol'), 'Polish');
    expect(languageLabel('ukr'), 'Ukrainian');
    expect(languageLabel('xyz'), 'XYZ');
    expect(languageLabel(null), 'Unknown language');
  });

  test('what the engine finds inside a file becomes its languages', () {
    final probe = parseVideoProbe(trackList: '''[
      {"type":"video","codec":"h264"},
      {"type":"audio","lang":"jpn","demux-channel-count":2,"default":true},
      {"type":"audio","lang":"eng","demux-channel-count":6},
      {"type":"sub","lang":"eng","title":"Signs & Songs","forced":true},
      {"type":"sub","lang":"eng","hearing-impaired":true}
    ]''');
    final l = languagesOf(probe);
    expect([for (final t in l.sound) (t.language, t.channels, t.isDefault)], [('jpn', 2, true), ('eng', 6, false)]);
    expect([for (final t in l.subtitles) (t.language, t.forced, t.sdh)], [('eng', true, false), ('eng', false, true)]);
  });

  test('subtitle files beside a video: language and kind from the name', () {
    const video = 'D:\\Films\\Film (2021)\\Film (2021).mkv';
    LangTrack f(String name) => subtitleFileTrack('D:\\Films\\Film (2021)\\$name', video);
    expect((f('Film (2021).en.srt').language, f('Film (2021).en.srt').sdh), ('eng', false));
    expect(f('Film (2021).en.sdh.srt').sdh, isTrue);
    expect(f('Film (2021).en.forced.srt').forced, isTrue);
    expect(f('3_English.srt').language, 'eng');
    expect(f('Film (2021).pol.srt').language, 'pol');
    expect(f('Film (2021).srt').language, isNull);
  });

  test("a Jellyfin item's sound tracks and subtitle kinds are kept", () {
    final dir = Directory.systemTemp.createTempSync('ht_langs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final made = videoFromJellyfin(
      {
        'Id': 'f1',
        'Type': 'Movie',
        'Name': 'Akira',
        'MediaSources': [
          {
            'Container': 'mkv',
            'MediaStreams': [
              {'Type': 'Video', 'Codec': 'h264', 'Index': 0},
              {'Type': 'Audio', 'Index': 1, 'Language': 'jpn', 'Channels': 6, 'IsDefault': true},
              {'Type': 'Audio', 'Index': 2, 'Language': 'eng', 'Channels': 2, 'Title': 'English Dub'},
              {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 3, 'IsExternal': false, 'Language': 'eng', 'IsForced': true, 'DisplayTitle': 'English'},
              {'Type': 'Subtitle', 'Codec': 'subrip', 'Index': 4, 'IsExternal': true, 'Language': 'eng', 'IsHearingImpaired': true, 'DisplayTitle': 'English SDH'},
            ],
          },
        ],
      },
      serverKey: 's1',
      view: const JellyfinView('films', 'Films', 'movies'),
      pictureDir: dir.path,
    )!;
    final v = made.video;
    expect([for (final t in v.languages!.sound) (t.language, t.channels, t.title)],
        [('jpn', 6, null), ('eng', 2, 'English Dub')]);
    // The server's subtitles stay in VideoItem.subtitles, now with their kind.
    final infos = [for (final s in v.subtitles) serverSubtitleInfo(s)!];
    expect([for (final i in infos) (i.forced, i.sdh, i.embedded)], [(true, false, true), (false, true, false)]);
    final s = languagesIn([v]);
    expect([for (final l in s.sound) l.label], ['English', 'Japanese (5.1)']);
    expect([for (final l in s.subtitles) (l.name, l.inFile, l.separate)],
        [('English (forced)', true, false), ('English (SDH)', false, true)]);
  });

  test("a show's languages: how many episodes have each, and ones still being looked at", () {
    const engJpn = VideoLanguages(sound: [LangTrack(language: 'jpn', channels: 2), LangTrack(language: 'en', channels: 6)]);
    const jpnOnly = VideoLanguages(sound: [LangTrack(language: 'jpn')], subtitles: [LangTrack(language: 'eng')]);
    final eps = [
      _video('Show S01E01', episode: 1, langs: engJpn, subs: ['D:\\Shows\\Show\\Show S01E01.pol.srt']),
      _video('Show S01E02', episode: 2, langs: jpnOnly),
      _video('Show S01E03', episode: 3, langs: jpnOnly, subs: ['D:\\Shows\\Show\\Show S01E03.en.srt']),
      _video('Show S01E04', episode: 4), // not looked inside yet
    ];
    final s = languagesIn(eps);
    expect(s.counted, 3);
    expect(s.waiting, 1);
    expect([for (final l in s.sound) (l.label, l.count)], [('Japanese', 3), ('English (5.1)', 1)]);
    // English: inside the file on two, a separate file on one (E03 has both: counted once).
    final english = s.subtitles.firstWhere((l) => l.name == 'English');
    expect((english.count, english.inFile, english.separate), (2, true, true));
    expect([for (final l in s.subtitles) (l.name, l.count)], [('English', 2), ('Polish', 1)]);
    expect(soundLanguageNames(eps.first), ['Japanese', 'English']);
    expect(tvLanguageLines(eps), ['Sound: Japanese, English (5.1) (1 of 3)', 'Subtitles: English (2 of 3), Polish (1 of 3)']);
  });

  testWidgets('the page shows Sound and Subtitles, and which episodes have one only some have', (tester) async {
    const both = VideoLanguages(sound: [LangTrack(language: 'jpn'), LangTrack(language: 'eng')]);
    const one = VideoLanguages(sound: [LangTrack(language: 'jpn')]);
    final eps = [
      _video('First', episode: 1, langs: both, subs: ['D:\\Shows\\Show\\First.en.srt']),
      _video('Second', episode: 2, langs: one, subs: ['D:\\Shows\\Show\\Second.en.srt']),
    ];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: VideoLanguagesSection(videos: eps))));
    expect(find.text('Sound'), findsOneWidget);
    expect(find.text('Subtitles'), findsOneWidget);
    expect(find.text('Japanese'), findsOneWidget);
    expect(find.text('English · 1 of 2'), findsOneWidget);
    expect(find.text('English'), findsOneWidget); // the subtitles: both episodes
    await tester.tap(find.text('English · 1 of 2'));
    await tester.pumpAndSettle();
    expect(find.text('Sound: English'), findsOneWidget);
    expect(find.text('S01E01  First'), findsOneWidget);
    expect(find.text('S01E02  Second'), findsNothing);
  });

  testWidgets('nothing known yet: says it is looking', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: VideoLanguagesSection(videos: [_video('x')]))));
    expect(find.byKey(const ValueKey('languages-waiting')), findsOneWidget);
    expect(find.text('Sound'), findsNothing);
  });

  group('language choices per type (Settings › Videos › Languages)', () {
    // (id, language, title)
    const sound = [('1', 'jpn', null), ('2', 'eng', 'Commentary'), ('3', 'en', 'English Dub')];
    const subs = [('1', 'eng', 'Signs & Songs'), ('2', 'eng', 'English SDH'), ('3', 'eng', 'Full'), ('4', 'pol', null)];
    String? lang((String, String, String?) t) => t.$2;
    String? title((String, String, String?) t) => t.$3;

    test('sound: the first in the language, never a commentary; none there leaves it', () {
      expect(pickSound(sound, const TypeLanguages(sound: 'eng'), language: lang, title: title)?.$1, '3');
      expect(pickSound(sound, const TypeLanguages(sound: 'jpn'), language: lang, title: title)?.$1, '1');
      expect(pickSound(sound, const TypeLanguages(sound: 'ger'), language: lang, title: title), isNull);
      expect(pickSound(sound, TypeLanguages.asIs, language: lang, title: title), isNull);
    });

    test('subtitles: off, forced only, or a language (full ones before SDH and forced)', () {
      SubtitlePick<(String, String, String?)> pick(TypeLanguages t, {String? heard}) =>
          pickSubtitles(subs, t, language: lang, title: title, soundLanguage: heard);
      expect(pick(TypeLanguages.asIs), isA<KeepSubtitles>());
      expect(pick(const TypeLanguages(subtitles: SubtitleWant.off)), isA<NoSubtitles>());
      expect((pick(const TypeLanguages(subtitles: SubtitleWant.forcedOnly), heard: 'en') as UseSubtitles).track.$1, '1');
      expect(pickSubtitles(subs.sublist(1), const TypeLanguages(subtitles: SubtitleWant.forcedOnly), language: lang, title: title),
          isA<NoSubtitles>());
      const english = TypeLanguages(subtitles: SubtitleWant.language, subtitleLanguage: 'eng');
      expect((pick(english) as UseSubtitles).track.$1, '3');
      const polish = TypeLanguages(subtitles: SubtitleWant.language, subtitleLanguage: 'pl');
      expect((pick(polish) as UseSubtitles).track.$1, '4');
      // A language the video hasn't got: its own choice stays.
      expect(pick(const TypeLanguages(subtitles: SubtitleWant.language, subtitleLanguage: 'spa')), isA<KeepSubtitles>());
    });

    test('saved and read back; "as the video has them" is not saved', () {
      const anime = TypeLanguages(sound: 'jpn', subtitles: SubtitleWant.language, subtitleLanguage: 'eng');
      expect(TypeLanguages.fromJson(anime.toJson()), anime);
      expect(TypeLanguages.asIs.toJson(), isEmpty);
      expect(TypeLanguages.fromJson({'subtitles': 'language'}).isAsIs, isTrue); // no language given
      expect(languageTypes, everyElement(isIn(['Anime', 'TV', 'Films'])));
      expect([for (final t in languageTypes) videoType(t)], languageTypes);
    });
  });

  test('the Sound language filter: by video and by collection', () {
    const jpn = VideoLanguages(sound: [LangTrack(language: 'jpn')]);
    const both = VideoLanguages(sound: [LangTrack(language: 'jpn'), LangTrack(language: 'eng')]);
    final a = _video('a', langs: jpn), b = _video('b', langs: both);
    final english = chooseVideos([a, b], const VideoChoice(sound: 'English'), placeOf: (_) => null);
    expect(english, [b]);
    expect(soundLanguagesOf(videos: [a, b]), ['English', 'Japanese']);
    expect(const VideoChoice(sound: 'English').filters, 1);
    expect(const VideoChoice(sound: 'English').copyWith(clear: {'sound'}).sound, isNull);
  });
}

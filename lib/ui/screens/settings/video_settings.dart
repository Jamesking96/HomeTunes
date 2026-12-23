// Settings › Videos (0.1.40): like Settings › Audiobooks, for the Videos tab.
//   Watching: skip back / forward amounts (the player's buttons, ← → and J / L, double-tap on a
//             phone), the speed for collections that haven't had one chosen, rewinding a little
//             when carrying on, the preview above the progress bar (0.1.84), smoother video on phones (0.1.57: drawing straight from the
//             video chip), turning a phone for full screen (0.2.27), and a separate equaliser preset for videos.
//   Where your videos are: the video folders (the same list as Settings › Folders & scanning).
//   Your edits: whether edits are also saved into .nfo files beside the videos.
//   Look: the usual picture shape for videos and for collections (wide, tall or square); each
//         video or collection can have its own in Edit details / Edit collection.
// Settings are saved through LibraryModel (settings.json), EqualizerModel (equalizer.json) and
// VideoLibraryModel (videos.json).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../models/video_item.dart';
import '../../../services/video_drawing.dart' show setVideoEdgeTrim;
import '../../../state/equalizer_model.dart';
import '../../../state/library_model.dart';
import '../../../state/player_model.dart';
import '../../../state/video_library_model.dart';
import '../../theme.dart';
import '../../widgets/listening_controls.dart' show SpeedButton;
import '../../widgets/save_nfo.dart' show canSaveNfo;
import '../../widgets/subtitle_size_preview.dart';
import '../../widgets/turn_full_screen.dart' show phoneSideOf;
import '../../tv/tv_focus.dart' show tvModeOf;
import '../equalizer_screen.dart';
import '../special_seasons.dart' show SpecialSeasonTitlesSection;
import 'library_settings.dart' show VideoFoldersSection;
import 'settings_widgets.dart';
import '../../../state/settings/settings_groups.dart' as prefs;
import '../../../state/settings/type_languages.dart';
import '../../../state/video_languages_summary.dart' show languageLabel;
import '../../widgets/card_size_button.dart' show CardSizeTile;

class VideoSettings extends StatelessWidget {
  const VideoSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryModel>();
    final video = context.watch<prefs.VideoSettings>();
    final eq = context.watch<EqualizerModel>();
    final videos = context.watch<VideoLibraryModel>();
    final phone = phoneSideOf(context) != null;
    const skips = [5, 10, 15, 30, 45, 60];

    Widget shapes(String title, PictureShape value, ValueChanged<PictureShape> onChanged, String key) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SegmentedButton<PictureShape>(
                key: ValueKey(key),
                segments: const [
                  ButtonSegment(value: PictureShape.wide, icon: Icon(Icons.crop_16_9), label: Text('Wide')),
                  ButtonSegment(value: PictureShape.tall, icon: Icon(Icons.crop_portrait), label: Text('Tall')),
                  ButtonSegment(value: PictureShape.square, icon: Icon(Icons.crop_square), label: Text('Square')),
                ],
                selected: {value},
                onSelectionChanged: (v) => onChanged(v.first),
              ),
            ),
          ],
        );

    return SettingsPageList(
      intro: 'How videos play on the Videos tab. Music and audiobooks have their own settings.',
      children: [
        // --- How the Videos tab shows them (14 Dec 2026) ---
        const SettingsGroupTitle('Videos tab'),
        SettingTarget('videos-card-size', child: CardSizeTile(page: prefs.CardPage.videos, what: 'videos')),
        // --- Watching ---
        const SettingsGroupTitle('Watching'),
        SettingTarget(
          'video-skip-back',
          child: ChoiceTile<int>(
            title: 'Skip back',
            subtitle: 'The player\'s back button, the ← and J keys, and a double-tap on the left on a phone',
            value: video.videoSkipBackSeconds,
            options: skips,
            label: (v) => '$v seconds',
            onChanged: (v) => lib.updateVideoSettings(skipBackSeconds: v),
          ),
        ),
        SettingTarget(
          'video-skip-forward',
          child: ChoiceTile<int>(
            title: 'Skip forward',
            subtitle: 'The forward button, the → and L keys, and a double-tap on the right',
            value: video.videoSkipForwardSeconds,
            options: skips,
            label: (v) => '$v seconds',
            onChanged: (v) => lib.updateVideoSettings(skipForwardSeconds: v),
          ),
        ),
        SettingTarget(
          'video-speed',
          child: ChoiceTile<double>(
            title: 'Speed',
            subtitle: 'Each collection remembers its own speed once you change it while watching',
            value: video.defaultVideoSpeed,
            options: PlayerModel.speeds,
            label: SpeedButton.label,
            onChanged: (v) => lib.updateVideoSettings(defaultSpeed: v),
          ),
        ),
        SettingTarget(
          'video-rewind',
          child: SwitchListTile(
            title: const Text('Rewind a little when carrying on'),
            subtitle: const Text('A few seconds after a short pause, up to 30 seconds after a long break'),
            value: video.videoRewindOnResume,
            onChanged: (v) => lib.updateVideoSettings(rewindOnResume: v),
          ),
        ),
        // 0.1.84: the picture above the progress bar while moving through a video.
        SettingTarget(
          'video-seek-preview',
          child: SwitchListTile(
            title: const Text('Preview when moving through a video'),
            subtitle: const Text('A small picture and the time above the progress bar, while the mouse is over it '
                'or while you drag it (on a phone, while your finger is on it)'),
            value: video.videoSeekPreview,
            onChanged: (v) => lib.updateVideoSettings(seekPreview: v),
          ),
        ),
        // 23 Dec 2026: turning the phone (ui/widgets/turn_full_screen.dart). Not on a TV.
        if (!tvModeOf(context)) ...[
          SettingTarget(
            'video-turn',
            child: SwitchListTile(
              title: const Text('Turn the phone for full screen'),
              subtitle: Text(phone
                  ? 'With a video open, turning the phone sideways goes full screen and turning it upright comes '
                      'back. Needs the phone\'s auto-rotate. Nothing else in HomeTunes is affected.'
                  : 'Only changes anything on a phone.'),
              value: video.videoTurnFullScreen,
              onChanged: phone ? (v) => video.setTurning(on: v) : null,
            ),
          ),
          SettingTarget(
            'video-turn-when',
            child: ChoiceTile<bool>(
              title: 'When turning goes full screen',
              subtitle: video.videoTurnFullScreen || !phone ? null : 'Only matters with the switch above on',
              value: video.videoTurnOnlyPlaying,
              options: const [true, false],
              label: (v) => v ? 'While playing' : 'Paused too',
              onChanged: (v) => video.setTurning(onlyPlaying: v),
            ),
          ),
        ],
        // 0.2.8: subtitle size (the user: "Subtitles having a size setting somewhere appropriate").
        SettingTarget(
          'video-subtitle-size',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ChoiceTile<double>(
              key: const ValueKey('video-subtitle-size'),
              title: 'Subtitle size',
              subtitle: 'For every video; also in the player\'s Audio & subtitles',
              value: video.subtitleSize,
              options: prefs.VideoSettings.subtitleSizes,
              label: prefs.VideoSettings.subtitleSizeLabel,
              onChanged: (v) => lib.updateVideoSettings(subtitleSize: v),
            ),
            // 4 Nov 2026: an example of the size chosen, on a small picture.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SubtitleSizePreview(size: video.subtitleSize),
            ),
          ]),
        ),
        // 19 Dec 2026, Part 9: Skip intro and Next episode at the credits.
        const SettingsGroupTitle('Intros and credits',
            'For episodes whose intros and credits have been found (the download sorter\'s tool, for the folders it\'s '
            'set to). A video counts as watched once its credits start.'),
        SettingTarget(
          'video-skip-intros',
          child: ChoiceTile<prefs.SkipMode>(
            key: const ValueKey('video-skip-intros'),
            title: 'Intros',
            value: video.skipIntros,
            options: prefs.SkipMode.values,
            label: (m) => m.label,
            onChanged: (m) => video.setSkipping(intros: m),
          ),
        ),
        SettingTarget(
          'video-skip-recaps',
          child: ChoiceTile<prefs.SkipMode>(
            key: const ValueKey('video-skip-recaps'),
            title: 'Recaps ("Previously on…")',
            value: video.skipRecaps,
            options: prefs.SkipMode.values,
            label: (m) => m.label,
            onChanged: (m) => video.setSkipping(recaps: m),
          ),
        ),
        // Always listed (Settings search finds every setting on its page); they matter with Skip automatically.
        ...[
          SettingTarget(
            'video-auto-skip-wait',
            child: ChoiceTile<int>(
              key: const ValueKey('video-auto-skip-wait'),
              title: 'Skip automatically after',
              subtitle: 'With Skip automatically: the Skip button shows and fills up for this long first',
              value: video.autoSkipSeconds,
              options: prefs.VideoSettings.autoSkipChoices,
              label: (s) => s == 0 ? 'Straight away' : '$s second${s == 1 ? '' : 's'}',
              onChanged: (s) => video.setSkipping(autoSeconds: s),
            ),
          ),
          SettingTarget(
            'video-auto-skip-first',
            child: SwitchListTile(
              title: const Text('Skip automatically on the first episode too'),
              subtitle: const Text('Off: the first episode you play keeps its intro, so you hear the theme once'),
              value: video.autoSkipFirst,
              onChanged: (v) => video.setSkipping(autoFirst: v),
            ),
          ),
        ],
        SettingTarget(
          'video-next-at-credits',
          child: SwitchListTile(
            title: const Text('Next episode as the credits start'),
            subtitle: const Text('Shows the next episode, with Watch credits to stay'),
            value: video.nextAtCredits,
            onChanged: (v) => video.setSkipping(atCredits: v),
          ),
        ),
        ...[
          SettingTarget(
            'video-next-plays-itself',
            child: SwitchListTile(
              title: const Text('Play it by itself'),
              subtitle: const Text('After a countdown, unless there\'s a scene after the credits'),
              value: video.nextPlaysItself,
              onChanged: (v) => video.setSkipping(playsItself: v),
            ),
          ),
          SettingTarget(
              'video-next-countdown',
              child: ChoiceTile<int>(
                key: const ValueKey('video-next-countdown'),
                title: 'Countdown',
                value: video.nextCountdownSeconds,
                options: prefs.VideoSettings.countdownChoices,
                label: (s) => '$s seconds',
                onChanged: (s) => video.setSkipping(countdown: s),
              ),
            ),
        ],
        // 19 Dec 2026, Part 9: sound and subtitle languages for each type, used when a show or film
        // has no choice of its own (made in the player's Audio & subtitles, which still wins).
        SettingTarget('video-languages', child: _TypeLanguagesSection(video: video)),
        // 0.1.57: draw straight from the phone's video chip (services/video_drawing.dart).
        SettingTarget(
          'video-direct',
          child: SwitchListTile(
            title: const Text('Smoother video on phones'),
            subtitle: Text(Platform.isAndroid
                ? 'Shows videos straight from the phone\'s video chip (not music videos, which always '
                    'play the usual way). Turn this off if a video shows '
                    'a black picture. Takes effect the next time a video opens.'
                : 'Only changes anything on a phone.'),
            value: video.videoDirectDrawing,
            onChanged: Platform.isAndroid ? (v) => lib.updateVideoSettings(directDrawing: v) : null,
          ),
        ),
        // 0.2.18: the green line some TVs showed under videos (services/video_drawing.dart).
        SettingTarget(
          'video-trim-edge',
          child: SwitchListTile(
            title: const Text('Trim the edge of the picture'),
            subtitle: Text(Platform.isAndroid
                ? 'Some video chips leave a strip of unused picture under the video, which shows as a '
                    'green line. This trims it off. Turn it off only if videos start to stutter. '
                    'Takes effect the next time a video opens.'
                : 'Only changes anything on a phone or TV.'),
            value: video.videoTrimEdge,
            onChanged: Platform.isAndroid
                ? (v) {
                    lib.updateVideoSettings(trimEdge: v);
                    setVideoEdgeTrim(v);
                  }
                : null,
          ),
        ),
        SettingTarget(
          'video-eq',
          child: SwitchListTile(
            title: const Text('Separate equaliser for videos'),
            subtitle: Text(eq.separateVideos
                ? 'Videos have their own preset (now ${eq.videoPreset.name}).'
                : 'Videos use the same equaliser preset as music.'),
            value: eq.separateVideos,
            onChanged: eq.setSeparateVideos,
            secondary: IconButton(
              tooltip: 'Open the equaliser',
              icon: const Icon(Icons.equalizer),
              onPressed: () => openEqualizer(context, forVideos: true),
            ),
          ),
        ),
        // --- Where your videos are ---
        const SettingsGroupTitle('Where your videos are'),
        // The same list as Settings › Folders & scanning.
        SettingTarget('video-folders', child: const VideoFoldersSection()),
        if (canSaveNfo)
          SettingTarget(
            'video-nfo',
            child: SwitchListTile(
              title: const Text('Also save edits into .nfo files'),
              subtitle: const Text(
                  'When you edit a video or a collection, its details are also written into small .nfo files beside '
                  'the videos, which Kodi, Jellyfin and Plex read too. The videos themselves aren\'t changed.'),
              value: videos.saveNfo,
              onChanged: videos.setSaveNfo,
            ),
          ),
        // The titles offered for special seasons (0.1.66, special_seasons.dart).
        SettingTarget('special-season-titles', child: const SpecialSeasonTitlesSection()),
        // --- Look ---
        const SettingsGroupTitle('Look'),
        SettingTarget(
          'video-shape',
          child: shapes('Video picture shape', video.videoPictureShape, (s) => lib.updateVideoSettings(videoShape: s),
              'video-shape-choice'),
        ),
        SettingTarget(
          'collection-shape',
          child: shapes('Collection poster shape', video.collectionPictureShape,
              (s) => lib.updateVideoSettings(collectionShape: s), 'collection-shape-choice'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Text(
            'These are the usual shapes. Each video can have its own in Edit details, and each collection in Edit '
            'collection. Tall suits film and series posters.',
            style: TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
        ),
      ],
    );
  }
}

/// Settings › Videos › Languages (19 Dec 2026, Part 9): for Anime, TV and Films, the sound to pick
/// and what to do about subtitles, when a show or film has no choice of its own.
class _TypeLanguagesSection extends StatelessWidget {
  const _TypeLanguagesSection({required this.video});
  final prefs.VideoSettings video;

  @override
  Widget build(BuildContext context) {
    const soundOptions = ['', ...offeredLanguages];
    final subtitleOptions = ['asIs', 'off', 'forcedOnly', for (final l in offeredLanguages) 'lang:$l'];
    String subtitleValue(TypeLanguages t) => switch (t.subtitles) {
          SubtitleWant.language => 'lang:${t.subtitleLanguage}',
          final w => w.name,
        };
    String subtitleLabel(String v) => v.startsWith('lang:')
        ? 'In ${languageLabel(v.substring(5))}'
        : SubtitleWant.named(v).label;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SettingsGroupTitle('Languages',
          'For each type, the sound and subtitles to start with. A choice made for a show or film in the player\'s '
          'Audio & subtitles still comes first, and a video without the language plays as it is.'),
      for (final type in languageTypes) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(type, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        ChoiceTile<String>(
          key: ValueKey('video-languages-sound:$type'),
          title: 'Sound',
          value: video.languagesFor(type).sound ?? '',
          options: soundOptions,
          label: (v) => v.isEmpty ? 'As the video has it' : languageLabel(v),
          onChanged: (v) {
            final now = video.languagesFor(type);
            video.setTypeLanguages(type,
                TypeLanguages(sound: v.isEmpty ? null : v, subtitles: now.subtitles, subtitleLanguage: now.subtitleLanguage));
          },
        ),
        ChoiceTile<String>(
          key: ValueKey('video-languages-subtitles:$type'),
          title: 'Subtitles',
          value: subtitleValue(video.languagesFor(type)),
          options: subtitleOptions,
          label: subtitleLabel,
          onChanged: (v) {
            final now = video.languagesFor(type);
            video.setTypeLanguages(
                type,
                v.startsWith('lang:')
                    ? TypeLanguages(sound: now.sound, subtitles: SubtitleWant.language, subtitleLanguage: v.substring(5))
                    : TypeLanguages(sound: now.sound, subtitles: SubtitleWant.named(v)));
          },
        ),
      ],
    ]);
  }
}

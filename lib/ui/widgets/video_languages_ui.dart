// Sound and subtitle languages on film and show pages (19 Dec 2026, Part 9 step 2).
//
// The user: "Add a section on the details page of medias like shows to also list languages we have
// for the stream alongside what subtitles we have." [VideoLanguagesSection] shows two rows of chips,
// Sound and Subtitles, from state/video_languages_summary.dart. A chip says where the subtitles are
// when pointed at ("Inside the video", "A separate file"), and one that only some episodes have says
// so ("Polish · 8 of 24"); pressing it lists which. [tvLanguageLines] is the TV's version: plain lines
// for its page headers.
import 'package:flutter/material.dart';

import '../../models/video_item.dart';
import '../../state/video_languages_summary.dart';
import '../theme.dart';

class VideoLanguagesSection extends StatelessWidget {
  const VideoLanguagesSection({super.key, required this.videos, this.what = 'episodes', this.padding = EdgeInsets.zero});

  /// A film's parts or a show's episodes.
  final List<VideoItem> videos;

  /// What the videos are called in "8 of 24 episodes".
  final String what;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final s = languagesIn(videos);
    if (s.isEmpty && s.waiting == 0) return const SizedBox.shrink();
    final total = s.counted;
    Widget row(String label, String key, List<LanguageLine> lines, {required bool subtitles}) => Wrap(
          key: ValueKey('languages-$key'),
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: 80, child: Text(label, style: TextStyle(color: AppColors.textDim))),
            for (final l in lines) _chip(context, l, total, subtitles: subtitles),
          ],
        );
    return Padding(
      padding: padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (s.sound.isNotEmpty) row('Sound', 'sound', s.sound, subtitles: false),
        if (s.sound.isNotEmpty && s.subtitles.isNotEmpty) const SizedBox(height: 8),
        if (s.subtitles.isNotEmpty) row('Subtitles', 'subtitles', s.subtitles, subtitles: true),
        if (s.waiting > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              s.counted == 0
                  ? 'Looking inside ${videos.length == 1 ? 'the video' : 'the videos'} for their languages…'
                  : 'Still looking inside ${s.waiting} of the $what for their languages.',
              key: const ValueKey('languages-waiting'),
              style: TextStyle(color: AppColors.textDim, fontSize: 12),
            ),
          ),
      ]),
    );
  }

  Widget _chip(BuildContext context, LanguageLine l, int total, {required bool subtitles}) {
    final some = total > 1 && l.count < total;
    final where = !subtitles
        ? null
        : l.inFile && l.separate
            ? 'Inside some videos, a separate file for others'
            : l.inFile
                ? 'Inside the video'
                : 'A separate file';
    final tip = [
      ?where,
      if (some) 'In ${l.count} of $total $what – press to see which',
    ].join('\n');
    final chip = ActionChip(
      key: ValueKey('language:${subtitles ? 'sub' : 'sound'}:${l.name}'),
      visualDensity: VisualDensity.compact,
      label: Text(some ? '${l.label} · ${l.count} of $total' : l.label),
      onPressed: some ? () => _showWhich(context, l, subtitles: subtitles) : null,
    );
    return tip.isEmpty ? chip : Tooltip(message: tip, child: chip);
  }

  /// Lists the videos that have [l].
  void _showWhich(BuildContext context, LanguageLine l, {required bool subtitles}) {
    final have = [
      for (final v in videos)
        if ((subtitles ? languagesIn([v]).subtitles : languagesIn([v]).sound).any((x) => x.name == l.name)) v,
    ];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${subtitles ? 'Subtitles' : 'Sound'}: ${l.name}'),
        content: SizedBox(
          width: 420,
          child: ListView(shrinkWrap: true, children: [
            for (final v in have)
              ListTile(
                dense: true,
                title: Text(_name(v), maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  static String _name(VideoItem v) {
    final s = v.season, e = v.episode;
    final number = s != null && e != null ? 'S${s.toString().padLeft(2, '0')}E${e.toString().padLeft(2, '0')}  ' : '';
    return '$number${v.title}';
  }
}

/// "Sound: English (5.1), Japanese" and "Subtitles: English, Polish (8 of 24)" for the TV's headers.
List<String> tvLanguageLines(List<VideoItem> videos) {
  final s = languagesIn(videos);
  String join(List<LanguageLine> lines) => [
        for (final l in lines) s.counted > 1 && l.count < s.counted ? '${l.label} (${l.count} of ${s.counted})' : l.label,
      ].join(', ');
  return [
    if (s.sound.isNotEmpty) 'Sound: ${join(s.sound)}',
    if (s.subtitles.isNotEmpty) 'Subtitles: ${join(s.subtitles)}',
  ];
}

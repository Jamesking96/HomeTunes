// Editing ratings and extra details (Part 7 step 3, 12 Dec 2026; plan:
// claude/14_RATINGS_AND_NFO_PLAN.md): a "Ratings and details" section for Edit details (one video)
// and Edit collection (a film or a show). Audience score (out of 10), critics' score (%), tagline,
// studios, directed by, written by (commas between names), original title, premiered (a date or a
// year) and the cast (one per line, "Name as Role"). Each box has ↶ to put back what the files or
// the server say. Emptying a box keeps it empty.
import 'package:flutter/material.dart';

import '../../models/video_info.dart';
import '../theme.dart';

class VideoInfoForm {
  /// [now]: the details as they are (with the user's changes); [found]: as the files / server say.
  VideoInfoForm(VideoInfo? now, this.found) : _now = now {
    final n = now ?? VideoInfo.none;
    for (final f in VideoInfo.fields) {
      _boxes[f] = TextEditingController(text: textOf(n, f));
    }
  }

  final VideoInfo? _now;
  final VideoInfo? found;
  final _boxes = <String, TextEditingController>{};

  /// What's wrong with a box, shown under it; null when it's fine.
  final errors = <String, String>{};

  TextEditingController box(String field) => _boxes[field]!;

  void dispose() {
    for (final c in _boxes.values) {
      c.dispose();
    }
  }

  /// A field's value as it's typed in its box.
  static String textOf(VideoInfo info, String field) => switch (field) {
        'audience' => info.audience?.toStringAsFixed(1) ?? '',
        'critics' => info.critics == null ? '' : '${info.critics}',
        'tagline' => info.tagline ?? '',
        'studios' => info.studios.join(', '),
        'directors' => info.directors.join(', '),
        'writers' => info.writers.join(', '),
        'originalTitle' => info.originalTitle ?? '',
        'premiered' => info.premiered ?? '',
        'cast' => [for (final c in info.cast) c.role == null ? c.name : '${c.name} as ${c.role}'].join('\n'),
        _ => '',
      };

  static List<String> _names(String s) => [
        for (final n in s.split(RegExp(r'[,\n]'))) if (n.trim().isNotEmpty) n.trim(),
      ];

  /// The details the boxes say, or null (with [errors] filled in) when a box isn't right.
  VideoInfo? read() {
    errors.clear();
    String t(String f) => box(f).text.trim();
    double? audience;
    if (t('audience').isNotEmpty) {
      audience = VideoInfo.score(t('audience').replaceAll(',', '.'));
      if (audience == null) errors['audience'] = 'A score from 0.1 to 10, like 7.8';
    }
    int? critics;
    if (t('critics').isNotEmpty) {
      critics = VideoInfo.percent(t('critics'));
      if (critics == null) errors['critics'] = 'A percentage from 0 to 100';
    }
    final premiered = t('premiered');
    if (premiered.isNotEmpty && !RegExp(r'^\d{4}(-\d{2}(-\d{2})?)?$').hasMatch(premiered)) {
      errors['premiered'] = 'A date like 2023-05-05, or a year';
    }
    if (errors.isNotEmpty) return null;
    // The cast keeps the photos of the people who were already in it.
    final photos = {for (final c in [...?_now?.cast, ...?found?.cast]) if (c.photo != null) c.name.toLowerCase(): c.photo};
    final cast = <CastMember>[];
    for (final line in box('cast').text.split('\n')) {
      final l = line.trim();
      if (l.isEmpty) continue;
      final at = l.toLowerCase().lastIndexOf(' as ');
      final name = at > 0 ? l.substring(0, at).trim() : l;
      final role = at > 0 ? l.substring(at + 4).trim() : null;
      cast.add(CastMember(name, role: role == null || role.isEmpty ? null : role, photo: photos[name.toLowerCase()]));
    }
    String? text(String f) => t(f).isEmpty ? null : t(f);
    return VideoInfo(
      audience: audience,
      critics: critics,
      tagline: text('tagline'),
      studios: _names(t('studios')),
      directors: _names(t('directors')),
      writers: _names(t('writers')),
      originalTitle: text('originalTitle'),
      premiered: text('premiered'),
      imdbId: _now?.imdbId ?? found?.imdbId,
      tmdbId: _now?.tmdbId ?? found?.tmdbId,
      cast: cast,
    );
  }

  /// The section's boxes. [redraw] is called when a box changes (for its ↶).
  Widget build(BuildContext context, {required VoidCallback redraw, bool enabled = true}) {
    final f = found ?? VideoInfo.none;
    Widget field(String name, String label, {String? hint, int lines = 1, TextInputType? keyboard, double? width}) {
      final was = textOf(f, name);
      final c = box(name);
      final input = TextField(
        key: ValueKey('info-$name'),
        controller: c,
        enabled: enabled,
        minLines: lines == 1 ? 1 : 2,
        maxLines: lines,
        keyboardType: keyboard,
        onChanged: (_) => redraw(),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          errorText: errors[name],
          suffixIcon: was == c.text.trim()
              ? null
              : IconButton(
                  key: ValueKey('revert-info-$name'),
                  tooltip: was.isEmpty ? 'Back to none' : 'Back to: ${was.split('\n').first}',
                  icon: const Icon(Icons.undo, size: 20),
                  onPressed: enabled
                      ? () {
                          c.text = was;
                          errors.remove(name);
                          redraw();
                        }
                      : null,
                ),
        ),
      );
      return Padding(padding: const EdgeInsets.only(top: 8), child: width == null ? input : SizedBox(width: width, child: input));
    }

    return ExpansionTile(
      key: const ValueKey('info-section'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      title: const Text('Ratings and details'),
      subtitle: Text('Scores, tagline, studio, people, dates', style: TextStyle(color: AppColors.textDim, fontSize: 12)),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(spacing: 12, children: [
          field('audience', 'Audience score (out of 10)', hint: '7.8', keyboard: const TextInputType.numberWithOptions(decimal: true), width: 210),
          field('critics', 'Critics\' score (%)', hint: '92', keyboard: TextInputType.number, width: 170),
        ]),
        field('tagline', 'Tagline'),
        field('studios', 'Studio', hint: 'Commas between several'),
        field('directors', 'Directed by', hint: 'Commas between names'),
        field('writers', 'Written by', hint: 'Commas between names'),
        Wrap(spacing: 12, children: [
          field('originalTitle', 'Original title', width: 260),
          field('premiered', 'Premiered', hint: '2023-05-05', width: 140),
        ]),
        field('cast', 'Cast', hint: 'One per line: Name as Role', lines: 8),
      ],
    );
  }
}

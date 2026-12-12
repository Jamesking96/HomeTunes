// A film's or show's ratings and extra details on its page (Part 7, 10 Dec 2026; plan:
// claude/14_RATINGS_AND_NFO_PLAN.md): the "★ 7.8 · 🍅 92%" line, the tagline, the cast (with
// their photos from Jellyfin), and Directed by / Written by / Studio / Original title / Premiered /
// IMDb and TMDb links. Used by the film page and the show page; the TV has [tvInfoLines].
import 'dart:io';

import 'package:flutter/material.dart';

import '../../models/video_info.dart';
import '../../services/update_checker.dart' show UpdateChecker;
import '../theme.dart';

/// A star and "7.8", then "92% critics", or nothing when there are no ratings. Drawn with icons
/// (not ★ / 🍅 characters, which some fonts don't have).
class RatingsLine extends StatelessWidget {
  const RatingsLine({super.key, required this.info});
  final VideoInfo? info;

  @override
  Widget build(BuildContext context) {
    final a = info?.audience, c = info?.critics;
    if (a == null && c == null) return const SizedBox.shrink();
    const bold = TextStyle(fontWeight: FontWeight.w600);
    return Padding(
      key: const ValueKey('ratings-line'),
      padding: const EdgeInsets.only(top: 2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (a != null) ...[
          const Icon(Icons.star_rounded, size: 18, color: Color(0xFFF5C518)),
          const SizedBox(width: 3),
          Text(a.toStringAsFixed(1), key: const ValueKey('rating-audience'), style: bold),
          Text(' / 10', style: TextStyle(color: AppColors.textDim, fontSize: 12)),
        ],
        if (a != null && c != null) const SizedBox(width: 14),
        if (c != null) ...[
          Icon(Icons.rate_review_outlined, size: 16, color: AppColors.textDim),
          const SizedBox(width: 4),
          Text('$c%', key: const ValueKey('rating-critics'), style: bold),
          Text(' critics', style: TextStyle(color: AppColors.textDim, fontSize: 12)),
        ],
      ]),
    );
  }
}

/// "10 Dec 2026" from "2026-12-10" (or the text as it is).
String premieredText(String s) {
  final d = DateTime.tryParse(s);
  if (d == null) return s;
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${months[d.month - 1]} ${d.year}';
}

/// The tagline, the cast and the details, as sections for a page. [show] picks the TMDb link's
/// kind; [tagline] false leaves the tagline out (the show page puts it under the description).
List<Widget> videoInfoSections(BuildContext context, VideoInfo? info, {required bool show, bool tagline = true}) {
  if (info == null || info.isEmpty) return const [];
  Widget heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      );
  final rows = <(String, String)>[
    if (info.directors.isNotEmpty) ('Directed by', info.directors.join(', ')),
    if (info.writers.isNotEmpty) ('Written by', info.writers.join(', ')),
    if (info.studios.isNotEmpty) (info.studios.length == 1 ? 'Studio' : 'Studios', info.studios.join(', ')),
    if (info.originalTitle case final t?) ('Original title', t),
    if (info.premiered case final d?) (show ? 'First aired' : 'Premiered', premieredText(d)),
  ];
  final imdb = info.imdbId, tmdb = info.tmdbId;
  final links = [
    if (imdb != null && RegExp(r'^tt\d{5,10}$').hasMatch(imdb)) ('IMDb', Uri.https('www.imdb.com', '/title/$imdb/')),
    if (tmdb != null && RegExp(r'^\d{1,10}$').hasMatch(tmdb))
      ('TMDb', Uri.https('www.themoviedb.org', '/${show ? 'tv' : 'movie'}/$tmdb')),
  ];
  return [
    if (info.tagline case final t? when tagline)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(t, key: const ValueKey('info-tagline'), style: const TextStyle(fontStyle: FontStyle.italic, fontSize: 16)),
      ),
    if (info.cast.isNotEmpty) ...[
      heading('Cast'),
      SizedBox(
        height: 150,
        child: ListView(
          key: const ValueKey('info-cast'),
          scrollDirection: Axis.horizontal,
          children: [for (final c in info.cast) _CastCard(member: c)],
        ),
      ),
    ],
    if (rows.isNotEmpty || links.isNotEmpty) ...[
      heading('Details'),
      for (final (label, value) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 120, child: Text(label, style: TextStyle(color: AppColors.textDim))),
            Expanded(child: SelectableText(value)),
          ]),
        ),
      if (links.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Wrap(spacing: 8, children: [
            for (final (name, url) in links)
              ActionChip(
                key: ValueKey('info-link:$name'),
                avatar: const Icon(Icons.open_in_new, size: 16),
                label: Text(name),
                tooltip: url.toString(),
                onPressed: () => UpdateChecker.openInBrowser(url),
              ),
          ]),
        ),
    ],
  ];
}

class _CastCard extends StatelessWidget {
  const _CastCard({required this.member});
  final CastMember member;

  @override
  Widget build(BuildContext context) {
    final initials = member.name.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
    final fallback = CircleAvatar(radius: 40, backgroundColor: AppColors.surface, child: Text(initials, style: const TextStyle(fontSize: 22)));
    final photo = member.photo;
    return SizedBox(
      width: 104,
      child: Column(children: [
        photo == null
            ? fallback
            : ClipOval(
                child: Image(
                  image: ResizeImage(FileImage(File(photo)), width: 160, policy: ResizeImagePolicy.fit),
                  width: 80,
                  height: 80,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => fallback,
                ),
              ),
        const SizedBox(height: 6),
        Text(member.name, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        if (member.role case final r?)
          Text(r, maxLines: 1, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: AppColors.textDim)),
      ]),
    );
  }
}

/// The lines a TV page adds: ratings, the tagline, the director and the first few of the cast.
List<String> tvInfoLines(VideoInfo? info) {
  if (info == null) return const [];
  return [
    if (ratingTexts(info).isNotEmpty || info.tagline != null)
      [...ratingTexts(info), ?info.tagline].join(' · '),
    if (info.directors.isNotEmpty) 'Directed by ${info.directors.join(', ')}',
    if (info.cast.isNotEmpty) 'With ${info.cast.take(4).map((c) => c.name).join(', ')}',
  ];
}

// The cards in the Digital Books tab (step 1, 24 Dec 2026): a series ([ComicSeriesCard]) and one volume,
// chapter or issue on a series' page ([ComicBookCard]), with their menus (right-click, or press and
// hold). Covers are tall, 2 by 3; one the server has no picture for shows its name instead.
// Laid out like the audiobook cards, so [bookCardHeight] gives their height too.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/comic.dart';
import '../../models/download.dart' show KeepKind;
import '../../state/comics_model.dart';
import '../../state/downloads_model.dart' show DownloadItem;
import '../../state/library_model.dart';
import '../nav.dart';
import '../theme.dart';
import 'download_ui.dart';
import 'quick_links.dart';
import 'selectable_title.dart';

/// A comic cover's height for its width.
const comicCoverRatio = 1.5;

class ComicCover extends StatelessWidget {
  const ComicCover({super.key, required this.cover, required this.name, required this.width, this.radius = 6});
  final String? cover;

  /// Shown when there's no picture.
  final String name;
  final double width;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final blank = Container(
      color: AppColors.surfaceHigh,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Text(
        name,
        textAlign: TextAlign.center,
        maxLines: 5,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: AppColors.textDim, fontWeight: FontWeight.w600),
      ),
    );
    final file = cover;
    return ClipRRect(
      borderRadius: AppShape.circular(radius),
      child: SizedBox(
        width: width,
        height: width * comicCoverRatio,
        child: file == null
            ? blank
            // (The plain backing shows while the picture loads.)
            : ColoredBox(color: AppColors.surfaceHigh, child: Image(
                image: ResizeImage.resizeIfNeeded((width * 2).clamp(64, 800).round(), null, FileImage(File(file))),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => blank,
              )),
      ),
    );
  }
}

/// Cover, progress line, name and a second line: both cards.
class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.cover,
    required this.title,
    required this.line,
    required this.onTap,
    required this.onMenu,
    required this.ids,
    this.progress,
    this.finished = false,
    this.favourite = false,
  });
  final String? cover;
  final String title;
  final String line;
  final VoidCallback onTap;
  final void Function(Offset at) onMenu;

  /// The book, or every book in the series: for its downloads.
  final List<String> ids;

  /// 0 to 1; null shows no line.
  final double? progress;
  final bool finished;
  final bool favourite;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: AppShape.circular(8),
        onTap: onTap,
        onSecondaryTapUp: (d) => onMenu(d.globalPosition),
        onLongPress: () {
          final box = context.findRenderObject() as RenderBox;
          onMenu(box.localToGlobal(box.size.center(Offset.zero)));
        },
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: LayoutBuilder(
            builder: (context, c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Stack(children: [
                ComicCover(cover: cover, name: title, width: c.maxWidth),
                Positioned(left: 0, right: 0, top: 0, child: DownloadProgressBar(ids: ids)),
                Positioned(left: 6, bottom: 6, child: DownloadedMark(ids: ids)),
                if (favourite)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Icon(Icons.favorite, size: 18, color: accent, shadows: const [Shadow(blurRadius: 4)]),
                  ),
                if (finished)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                      child: Icon(Icons.check, size: 14, color: AppColors.current.onAccent, semanticLabel: 'Finished'),
                    ),
                  ),
              ]),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: progress == null
                    ? const SizedBox(height: 3)
                    : ClipRRect(
                        borderRadius: AppShape.circular(2),
                        child: LinearProgressIndicator(value: progress, minHeight: 3, backgroundColor: AppColors.surfaceHigh),
                      ),
              ),
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: AppColors.textDim, fontSize: 13)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// What the menus offer for downloading [items], as menu entries.
List<(String, IconData, String, VoidCallback)> _downloads(BuildContext context, List<DownloadItem> items, {ComicSeries? keep}) => [
      for (final o in downloadOptions(context, items, keep: keep == null ? null : comicKeep(keep))) (o.key, o.icon, o.label, () => o.run()),
    ];

/// Everything in [s], to download.
List<DownloadItem> comicDownloads(ComicSeries s) => [for (final b in s.all) DownloadItem.comic(b, s)];

/// [s] as something to keep offline.
({KeepKind kind, String key, String label}) comicKeep(ComicSeries s) => (kind: KeepKind.comic, key: s.key, label: s.name);

Future<void> _menu(BuildContext context, Offset at, List<(String, IconData, String, VoidCallback)> items) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final run = await showMenu<VoidCallback>(
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      for (final (key, icon, text, run) in items)
        PopupMenuItem(
          key: ValueKey('comic-menu-$key'),
          value: run,
          child: ListTile(leading: Icon(icon), title: Text(text), contentPadding: EdgeInsets.zero),
        ),
    ],
  );
  run?.call();
}

/// "Read Volume 1", "Continue Chapter 12", "Read again": what the next book in [s] is.
String readLabel(ComicsModel m, ComicSeries s) {
  if (m.stateOf(s) == ComicState.finished && s.all.every((b) => m.placeOf(b) == null)) return 'Read again';
  final b = m.nextIn(s), verb = m.placeOf(b) != null ? 'Continue' : 'Read';
  return s.all.length == 1 ? verb : '$verb ${b.numberLabel ?? b.title}';
}

/// A series, in the Digital Books tab. Tap to open its page.
class ComicSeriesCard extends StatelessWidget {
  const ComicSeriesCard({super.key, required this.series});
  final ComicSeries series;

  @override
  Widget build(BuildContext context) {
    final comics = context.watch<ComicsModel>();
    final state = comics.stateOf(series);
    final fav = comics.isFavourite(series);
    final done = comics.finishedIn(series);
    final allDone = state == ComicState.finished;
    final nav = context.read<AppNav>();
    return _Card(
      key: ValueKey('comic-series:${series.key}'),
      cover: series.cover,
      title: series.name,
      line: done == 0 && state == ComicState.inProgress
          ? '${series.counts} · started'
          : done == 0
          ? series.counts
          : '${series.counts} · ${allDone ? 'finished' : '$done read'}',
      progress: state == ComicState.inProgress ? done / series.all.length : null,
      finished: allDone,
      favourite: fav,
      ids: [for (final b in series.all) b.id],
      onTap: () => nav.openComicSeries(series.key),
      onMenu: (at) {
        final lib = context.read<LibraryModel>();
        final link = QuickLink(QuickLinkKind.comic, series.key, series.name);
        final inSidebar = lib.isQuickLink(link.kind, link.id);
        _menu(context, at, [
          ('open', Icons.open_in_new, 'Open', () => nav.openComicSeries(series.key)),
          ('read', Icons.menu_book, readLabel(comics, series), () => nav.readComic(series, comics.nextIn(series))),
          (
            'favourite',
            fav ? Icons.favorite : Icons.favorite_border,
            fav ? 'Remove from favourites' : 'Add to favourites',
            () => comics.setFavourite(series, !fav),
          ),
          ('sidebar', quickLinkMenuIcon(inSidebar), quickLinkMenuText(inSidebar), () => lib.toggleQuickLink(link)),
          (
            'finished',
            allDone ? Icons.remove_done : Icons.done_all,
            allDone ? 'Mark all as not finished' : 'Mark all as finished',
            () => comics.setFinished(series.all, !allDone),
          ),
          ..._downloads(context, comicDownloads(series), keep: series),
          ('copy', Icons.content_copy, 'Copy title', () => copyTitle(context, series.name)),
        ]);
      },
    );
  }
}

/// One volume, chapter, issue or extra, on its series' page.
class ComicBookCard extends StatelessWidget {
  const ComicBookCard({super.key, required this.book, required this.series, this.alone = false});
  final ComicBook book;
  final ComicSeries series;

  /// Away from its series' page (Search): the series' name is on it too.
  final bool alone;

  @override
  Widget build(BuildContext context) {
    final comics = context.watch<ComicsModel>();
    final done = comics.isFinished(book);
    final place = comics.placeOf(book);
    final nav = context.read<AppNav>();
    final at = series.books.indexOf(book);
    final year = book.year == null ? '' : '${book.year}';
    return _Card(
      key: ValueKey('comic-book:${book.id}'),
      cover: book.cover,
      title: alone ? series.name : book.numberLabel ?? book.title,
      line: alone
          ? book.label
          : place != null
          ? 'Page ${place.page + 1} of ${place.pages}'
          : book.number == null || book.title.isEmpty
              ? year
              : book.title,
      progress: place == null ? null : (place.page + place.down + 1) / (place.pages + 1),
      finished: done,
      ids: [book.id],
      onTap: () => nav.readComic(series, book),
      onMenu: (pos) => _menu(context, pos, [
        ('read', Icons.menu_book, place == null ? 'Read' : 'Carry on reading', () => nav.readComic(series, book)),
        (
          'finished',
          done ? Icons.remove_done : Icons.check,
          done ? 'Mark as not finished' : 'Mark as finished',
          () => comics.setFinished([book], !done),
        ),
        // Catching up with what was read somewhere else.
        if (at > 0)
          (
            'finished-to-here',
            Icons.done_all,
            'Mark everything up to here as finished',
            () => comics.setFinished(series.books.take(at + 1), true),
          ),
        ..._downloads(context, [DownloadItem.comic(book, series)]),
        ('copy', Icons.content_copy, 'Copy title', () => copyTitle(context, '${series.name} ${book.label}')),
      ]),
    );
  }
}

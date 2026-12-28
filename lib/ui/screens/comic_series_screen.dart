// One manga or comic series' page (the Digital Books tab, step 1, 24 Dec 2026): its cover, name, how many
// volumes / chapters / issues and how many are finished, a favourite heart and Mark all as
// finished; then its books in reading order as cards, and its extras (specials, one-offs) under
// their own heading. Opened through AppNav.openComicSeries and looked up on each build, so a new
// read of the server shows at once.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/comic.dart';
import '../../state/comics_model.dart';
import '../../state/settings/settings_groups.dart' as prefs;
import '../nav.dart';
import '../theme.dart';
import '../widgets/book_card.dart' show bookCardHeight;
import '../widgets/card_size_button.dart';
import '../widgets/cards.dart';
import '../widgets/comic_card.dart';
import '../widgets/download_ui.dart';
import '../widgets/quick_links.dart';
import '../widgets/selectable_title.dart';

class ComicSeriesScreen extends StatelessWidget {
  const ComicSeriesScreen({super.key, required this.seriesKey});
  final String seriesKey;

  @override
  Widget build(BuildContext context) {
    final comics = context.watch<ComicsModel>();
    final series = comics.byKey(seriesKey);
    if (series == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const EmptyState(
          icon: Icons.collections_bookmark_outlined,
          title: 'Series not found',
          message: 'It isn\'t on the server any more, or the server is switched off for manga and comics.',
        ),
      );
    }
    final wide = MediaQuery.sizeOf(context).width > 600;
    final accent = Theme.of(context).colorScheme.primary;
    final fav = comics.isFavourite(series);
    final done = comics.finishedIn(series), all = series.all.length;
    final allDone = comics.stateOf(series) == ComicState.finished;
    // A book on its own page: what the server says about it.
    final overview = all == 1 ? series.all.first.overview : null;

    final info = Column(
      crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        SelectableTitle(
          series.name,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 3,
          style: TextStyle(fontSize: wide ? 34 : 24, fontWeight: FontWeight.w800, height: 1.15),
        ),
        const SizedBox(height: 6),
        Text(
          [series.counts, if (done > 0) allDone ? 'finished' : '$done of $all finished'].join(' · '),
          key: const ValueKey('comic-counts'),
          style: TextStyle(color: AppColors.textDim),
        ),
        if (overview != null) ...[
          const SizedBox(height: 10),
          Text(overview, maxLines: 6, overflow: TextOverflow.ellipsis),
        ],
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const ValueKey('comic-read'),
              icon: const Icon(Icons.menu_book),
              label: Text(readLabel(comics, series), overflow: TextOverflow.ellipsis),
              onPressed: () => context.read<AppNav>().readComic(series, comics.nextIn(series)),
            ),
            IconButton(
              key: const ValueKey('comic-favourite'),
              tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
              icon: Icon(fav ? Icons.favorite : Icons.favorite_border, color: fav ? accent : null),
              onPressed: () => comics.setFavourite(series, !fav),
            ),
            QuickLinkButton(link: QuickLink(QuickLinkKind.comic, series.key, series.name)),
            // Read offline (step 4): Download all, Keep offline….
            DownloadMenuButton(items: () => comicDownloads(series), keep: comicKeep(series)),
            OutlinedButton.icon(
              key: const ValueKey('comic-mark-all'),
              icon: Icon(allDone ? Icons.remove_done : Icons.done_all),
              label: Text(allDone ? 'Mark all as not finished' : 'Mark all as finished'),
              onPressed: () => comics.setFinished(series.all, !allDone),
            ),
          ],
        ),
      ],
    );
    final cover = ComicCover(cover: series.cover, name: series.name, width: wide ? 170 : 150);

    return Scaffold(
      appBar: AppBar(actions: const [CardSizeButton(page: prefs.CardPage.comics), SizedBox(width: 8)]),
      body: LayoutBuilder(builder: (context, c) {
        final cols = cardColumnsOf(context, prefs.CardPage.comics, c.maxWidth);
        final grid = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          mainAxisExtent: bookCardHeight((c.maxWidth - 16) / cols, comicCoverRatio),
        );
        Widget cards(List<ComicBook> books) => SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverGrid.builder(
                gridDelegate: grid,
                itemCount: books.length,
                itemBuilder: (_, i) => ComicBookCard(book: books[i], series: series),
              ),
            );
        return CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: wide
                  ? Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      cover,
                      const SizedBox(width: 24),
                      Expanded(child: info),
                    ])
                  : Column(children: [cover, const SizedBox(height: 16), info]),
            ),
          ),
          cards(series.books),
          if (series.extras.isNotEmpty) ...[
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 20, 16, 4),
                child: Text('Extras', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
            cards(series.extras),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ]);
      }),
    );
  }
}

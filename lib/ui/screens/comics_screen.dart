// The Digital Books tab (step 1, 24 Dec 2026; the user: "Its own tab", showing everything in Jellyfin's
// Books library, western comics too): every series as a grid of covers, laid out like the
// Audiobooks tab. Sub-tabs All · In progress · Not started · Finished · Favourites ·
// Downloaded (step 4), each with its own box to filter by name, sort and card size. PC and phone; the TV has no Digital Books tab.
//
// ComicsModel has the series; JellyfinComics reads them from the server.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/comic.dart';
import '../../state/comics_model.dart';
import '../../state/server_comics.dart';
import '../../state/servers_model.dart';
import '../../state/settings/settings_groups.dart' as prefs;
import '../nav.dart';
import '../theme.dart';
import '../widgets/book_card.dart' show bookCardHeight;
import '../widgets/card_size_button.dart';
import '../widgets/cards.dart';
import '../widgets/comic_card.dart';
import '../widgets/download_ui.dart' show downloadsOf;
import '../widgets/filter_sheet.dart';

enum ComicTab {
  all('All', 'Nothing here yet.'),
  inProgress('In progress', 'Nothing in progress.'),
  notStarted('Not started', 'Nothing waiting to be started.'),
  finished('Finished', 'Nothing finished yet.'),
  favourites('Favourites', 'No favourites yet. Tap the heart on a series to add it here.'),
  downloaded('Downloaded', 'Nothing downloaded yet. Choose Download in a series\' or volume\'s menu to read it '
      'without the server.');

  const ComicTab(this.label, this.empty);
  final String label;
  final String empty;
}

enum ComicSort {
  name('Name', SortWords.text),
  recentlyAdded('Recently added', SortWords.date),
  recentlyRead('Recently finished', SortWords.date),
  mostBooks('Most books', SortWords.number);

  const ComicSort(this.label, this.words);
  final String label;
  final SortWords words;
}

class ComicsScreen extends StatelessWidget {
  const ComicsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final comics = Provider.of<ComicsModel?>(context);
    const title = Text('Digital Books', style: TextStyle(fontWeight: FontWeight.w800));
    if (comics == null || comics.series.isEmpty) {
      return Scaffold(appBar: AppBar(title: title, actions: const [_ReadAgain()]), body: const _Empty());
    }
    return DefaultTabController(
      length: ComicTab.values.length,
      child: Scaffold(
        appBar: AppBar(
          title: title,
          actions: const [_ReadAgain()],
          bottom: TabBar(
            key: const ValueKey('comic-tabs'),
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [for (final t in ComicTab.values) Tab(text: t.label)],
          ),
        ),
        body: TabBarView(children: [for (final t in ComicTab.values) _ComicTabView(key: ValueKey(t), tab: t)]),
      ),
    );
  }
}

/// The servers read for manga and comics.
List<ServerEntry> _serversOf(BuildContext context, {bool listen = true}) => [
      for (final s in Provider.of<ServersModel?>(context, listen: listen)?.all ?? const <ServerEntry>[])
        if (JellyfinComics.readsComics(s)) s,
    ];

/// Reads the servers again, as Sync now in Settings › Servers does.
class _ReadAgain extends StatelessWidget {
  const _ReadAgain();

  @override
  Widget build(BuildContext context) {
    final reader = Provider.of<JellyfinComics?>(context);
    final servers = _serversOf(context);
    if (reader == null || servers.isEmpty) return const SizedBox.shrink();
    final busy = servers.any(reader.isSyncing);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        key: const ValueKey('comics-read'),
        tooltip: busy ? 'Reading the server…' : 'Read the server again',
        icon: busy
            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.refresh),
        onPressed: busy
            ? null
            : () {
                for (final s in servers) {
                  reader.sync(s);
                }
              },
      ),
    );
  }
}

/// Nothing to show: no server switched on for it yet, still reading, or what went wrong.
class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final reader = Provider.of<JellyfinComics?>(context);
    final servers = _serversOf(context);
    final settings = FilledButton.icon(
      key: const ValueKey('comics-open-settings'),
      icon: const Icon(Icons.dns_outlined),
      label: const Text('Open Settings › Servers'),
      onPressed: () => context.read<AppNav>().openSettings('server', setting: 'comics-server'),
    );
    if (reader == null || servers.isEmpty) {
      return EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'No manga or comics yet',
        message: 'HomeTunes shows the CBZ and CBR files in your Jellyfin server\'s Books library. '
            'Switch the server on for Digital Books to see them here.',
        action: settings,
      );
    }
    if (servers.any(reader.isSyncing)) {
      return EmptyState(
        icon: Icons.collections_bookmark_outlined,
        title: 'Looking for manga and comics…',
        message: reader.statusFor(servers.first),
      );
    }
    final failed = servers.where((s) => reader.okFor(s) == false).firstOrNull;
    return EmptyState(
      icon: Icons.collections_bookmark_outlined,
      title: failed == null ? 'No manga or comics found' : 'Couldn\'t read the server',
      message: failed == null
          ? 'The server\'s Books library has no CBZ or CBR files that you may open.'
          : reader.statusFor(failed),
      action: settings,
    );
  }
}

/// One sub-tab. Kept alive, so each remembers what was typed and sorted.
class _ComicTabView extends StatefulWidget {
  const _ComicTabView({super.key, required this.tab});
  final ComicTab tab;

  @override
  State<_ComicTabView> createState() => _ComicTabViewState();
}

class _ComicTabViewState extends State<_ComicTabView> with AutomaticKeepAliveClientMixin {
  final _search = TextEditingController();
  ComicSort _sort = ComicSort.name;
  bool _reversed = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ComicSeries> _shown(ComicsModel m) {
    final dl = widget.tab == ComicTab.downloaded ? downloadsOf(context, listen: true) : null;
    final words = _search.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final list = [
      for (final s in m.series)
        if (switch (widget.tab) {
              ComicTab.all => true,
              ComicTab.inProgress => m.stateOf(s) == ComicState.inProgress,
              ComicTab.notStarted => m.stateOf(s) == ComicState.notStarted,
              ComicTab.finished => m.stateOf(s) == ComicState.finished,
              ComicTab.favourites => m.isFavourite(s),
              ComicTab.downloaded => dl != null && s.all.any((b) => dl.isDownloaded(b.id)),
            } &&
            words.every(s.name.toLowerCase().contains))
          s,
    ];
    // m.series is A to Z already; the others fall back to the name.
    int by(int Function(ComicSeries) of, ComicSeries a, ComicSeries b) {
      final c = of(b).compareTo(of(a));
      return c != 0 ? c : compareNatural(a.name, b.name);
    }

    switch (_sort) {
      case ComicSort.name:
        break;
      case ComicSort.recentlyAdded:
        list.sort((a, b) => by((s) => s.addedMs, a, b));
      case ComicSort.recentlyRead:
        list.sort((a, b) => by(m.lastRead, a, b));
      case ComicSort.mostBooks:
        list.sort((a, b) => by((s) => s.all.length, a, b));
    }
    return reversedIf(_reversed, list);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final list = _shown(context.watch<ComicsModel>());
    return Column(children: [
      FilterBar<ComicSort>(
        controller: _search,
        hint: 'Filter by name',
        onChanged: (_) => setState(() {}),
        filtersActive: false,
        sort: _sort,
        sorts: ComicSort.values,
        sortLabel: (s) => s.label,
        onSort: (s) => setState(() {
          _sort = s;
          _reversed = false;
        }),
        sortWords: (s) => s.words,
        reversed: _reversed,
        onReversed: (r) => setState(() => _reversed = r),
        actions: const [CardSizeButton(page: prefs.CardPage.comics)],
      ),
      const SizedBox(height: 8),
      Expanded(
        child: list.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    _search.text.trim().isEmpty ? widget.tab.empty : 'No series match.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textDim),
                  ),
                ),
              )
            : LayoutBuilder(builder: (context, c) {
                final cols = cardColumnsOf(context, prefs.CardPage.comics, c.maxWidth);
                return GridView.builder(
                  key: PageStorageKey('comics-${widget.tab.name}'),
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisExtent: bookCardHeight((c.maxWidth - 16) / cols, comicCoverRatio),
                  ),
                  itemCount: list.length,
                  itemBuilder: (_, i) => ComicSeriesCard(series: list[i]),
                );
              }),
      ),
    ]);
  }
}

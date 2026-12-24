// The app's outer frame: everything that stays on screen around the pages.
//
// main.dart shows [Shell] as the MaterialApp's home. It lays out the seven tabs (each with its
// own Navigator from AppNav), plus the status strip (scan progress / errors), the multi-select
// bar and the player. Wide windows (desktop) get a left sidebar and a full player bar along the
// bottom; phones get a mini player above a bottom navigation bar. It also decides what the
// Android Back button does.
//
// TV mode (0.2.0): the sidebar, the page and the bars along the bottom are each a TvRegion, so a
// remote's arrow keys move within one part of the screen before crossing to the next.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../services/window_pin.dart';
import '../state/library_model.dart';
import '../models/book.dart';
import '../models/track.dart';
import '../state/downloads_model.dart' show DownloadItem;
import '../state/player_model.dart';
import '../state/playlists_model.dart';
import '../state/selection_model.dart';
import 'nav.dart';
import 'screens/books_screen.dart';
import 'screens/comics_screen.dart';
import 'screens/home_screen.dart';
import 'screens/library_screen.dart';
import 'screens/edit_book.dart';
import 'screens/edit_details.dart';
import 'screens/search_screen.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/videos_screen.dart';
import 'theme.dart';
import 'tv/tv_focus.dart';
import 'widgets/always_on_top_button.dart';
import 'widgets/download_ui.dart';
import 'widgets/escape_cancels.dart';
import 'widgets/player_controls.dart';
import 'widgets/quick_actions.dart';
import 'widgets/sidebar.dart';
import 'widgets/track_tile.dart';
import 'widgets/selection_bar.dart';

/// Wide screens get a sidebar + bottom player bar; phones get a mini player
/// above a bottom navigation bar.
class Shell extends StatelessWidget {
  const Shell({super.key});

  /// Window width (in logical pixels) at which the desktop layout takes over.
  static const wideBreakpoint = 840.0;

  @override
  Widget build(BuildContext context) {
    final nav = context.watch<AppNav>();
    final wide = MediaQuery.sizeOf(context).width >= wideBreakpoint;

    // All seven tabs stay alive in an IndexedStack (only the chosen one is shown), so each tab
    // keeps its scroll position and open pages while you're on another tab.
    final tabs = IndexedStack(
      index: nav.tab,
      children: [
        TabPages(navKey: nav.keys[0], root: const HomeScreen()),
        TabPages(navKey: nav.keys[1], root: const SearchScreen()),
        TabPages(navKey: nav.keys[2], root: const LibraryScreen()),
        TabPages(navKey: nav.keys[AppNav.booksTab], root: const BooksScreen()),
        TabPages(navKey: nav.keys[AppNav.comicsTab], root: const ComicsScreen()),
        TabPages(navKey: nav.keys[AppNav.videosTab], root: const VideosScreen()),
        TabPages(navKey: nav.keys[AppNav.settingsTab], root: const SettingsScreen()),
      ],
    );

    // The Back button / gesture. We never let the system close the app; instead, in order:
    // leave select mode, go back a page in this tab, jump to the Home tab, then (on Home)
    // hide the app so music keeps playing.
    final body = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final selection = context.read<SelectionModel>();
        if (selection.active) {
          selection.clear(); // Back leaves select mode first
          return;
        }
        final n = nav.current;
        if (n != null && n.canPop()) {
          n.pop();
        } else if (nav.tab != 0) {
          nav.selectTab(0);
        } else {
          await sendAppToBackground();
        }
      },
      child: tabs,
    );

    // Desktop layout: sidebar | pages, with the strips and the player bar underneath.
    if (wide) {
      return Scaffold(
        body: Column(children: [
          Expanded(
            child: Row(children: [
              const TvRegion(child: Sidebar()),
              Expanded(child: TvRegion(child: body)),
            ]),
          ),
          const TvRegion(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _StatusStrip(),
              _SelectionBar(),
              _PlayerBarWithPin(),
            ]),
          ),
        ]),
      );
    }

    // Phone layout: pages fill the screen; the strips, mini player and tab bar stack at the
    // bottom.
    return Scaffold(
      body: SafeArea(bottom: false, child: body),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        const _StatusStrip(),
        const _SelectionBar(),
        const MiniPlayer(),
        _withPin(context, const PhoneTabBar()),
      ]),
    );
  }

  /// A narrow PC window: the "Always on top" pin beside the tab bar (0.1.60). Phones can't keep
  /// a window on top, so there it's just the tab bar.
  static Widget _withPin(BuildContext context, Widget tabBar) {
    if (!WindowPin.available) return tabBar;
    return ColoredBox(
      color: NavigationBarTheme.of(context).backgroundColor ?? Theme.of(context).colorScheme.surfaceContainer,
      child: Row(children: [
        Expanded(child: tabBar),
        const Padding(padding: EdgeInsets.only(right: 8), child: AlwaysOnTopButton()),
      ]),
    );
  }
}

/// The phone's tab bar (also a narrow PC window's): Home to Videos. Settings has no button here
/// since Digital Books came (24 Dec 2026, the user: "Yes, assuming everything else works the same"): seven
/// were too tight, so it opens from the cog at the top of Home. It's still a tab like the others,
/// and while it shows no button is lit.
class PhoneTabBar extends StatelessWidget {
  const PhoneTabBar({super.key});

  /// The buttons in order. (The order must match the tab numbers in AppNav.)
  static const places = <(IconData, IconData, String)>[
    (Icons.home_outlined, Icons.home, 'Home'),
    (Icons.search, Icons.search, 'Search'),
    (Icons.library_music_outlined, Icons.library_music, 'Library'),
    (Icons.menu_book_outlined, Icons.menu_book, 'Books'),
    (Icons.collections_bookmark_outlined, Icons.collections_bookmark, 'Digital'), // Digital Books: the whole name wraps
    (Icons.video_library_outlined, Icons.video_library, 'Videos'),
  ];

  @override
  Widget build(BuildContext context) {
    final nav = context.watch<AppNav>();
    final lit = nav.tab < places.length;
    final bar = NavigationBar(
      // It always has one selected; with Settings showing, that one looks like the rest.
      selectedIndex: lit ? nav.tab : 0,
      indicatorColor: lit ? null : Colors.transparent,
      onDestinationSelected: nav.selectTab,
      destinations: [
        for (final (icon, selected, label) in places)
          NavigationDestination(
            icon: Icon(icon),
            selectedIcon: Icon(lit ? selected : icon),
            label: label,
            tooltip: label == 'Digital' ? 'Digital Books' : null,
          ),
      ],
    );
    if (lit) return bar;
    final scheme = Theme.of(context).colorScheme;
    final theme = NavigationBarTheme.of(context);
    return NavigationBarTheme(
      data: theme.copyWith(
        labelTextStyle: WidgetStatePropertyAll(
          theme.labelTextStyle?.resolve(const {}) ??
              Theme.of(context).textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        iconTheme: WidgetStatePropertyAll(
          theme.iconTheme?.resolve(const {}) ?? IconThemeData(size: 24, color: scheme.onSurfaceVariant),
        ),
      ),
      child: bar,
    );
  }
}

/// The player bar along the bottom with the "Always on top" pin at its right end (0.1.60, the
/// PC). It's there under every tab and page, whether music or a video is playing.
class _PlayerBarWithPin extends StatelessWidget {
  const _PlayerBarWithPin();

  @override
  Widget build(BuildContext context) {
    if (!WindowPin.available) return const DesktopPlayerBar();
    return ColoredBox(
      color: AppColors.surface,
      child: const Row(children: [
        Expanded(child: DesktopPlayerBar()),
        Padding(padding: EdgeInsets.only(right: 8), child: AlwaysOnTopButton()),
      ]),
    );
  }
}

/// Android: Back on the Home screen hides the app like the Home button does,
/// so the music keeps playing (closing the app would stop it).
const _appChannel = MethodChannel('hometunes/app');

// Asks the Android side (MainActivity.kt) to move the app to the background (also the TV frame's
// Back on Home, tv/tv_shell.dart). Does nothing on
// Windows, where there's no Back button to handle.
Future<void> sendAppToBackground() async {
  if (!Platform.isAndroid) return;
  try {
    await _appChannel.invokeMethod<void>('moveToBackground');
  } on PlatformException catch (e) {
    debugPrint('HomeTunes: could not move to background: $e');
  } on MissingPluginException {
    // Older Android shell without the hook: do nothing, as before.
  }
}

/// One tab's own page stack. It starts with [root] (e.g. HomeScreen) and AppNav pushes album,
/// artist, book pages etc. on top using [navKey].
class TabPages extends StatelessWidget {
  final GlobalKey<NavigatorState> navKey;
  final Widget root;
  const TabPages({super.key, required this.navKey, required this.root});

  @override
  Widget build(BuildContext context) {
    return Navigator(
      key: navKey,
      onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => root),
    );
  }
}

/// Thin line showing scan / sync progress or an error.
class _StatusStrip extends StatelessWidget {
  const _StatusStrip();

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryModel>();
    // Progress text changes many times a second during a scan: only this strip
    // redraws for it.
    return ValueListenableBuilder<String?>(
      valueListenable: lib.statusText,
      builder: (context, status, _) => _strip(lib, status),
    );
  }

  Widget _strip(LibraryModel lib, String? status) {
    // Progress wins over an old error, and an error over a message about damaged data files;
    // with none of them, the strip takes no space at all.
    final text = status ?? lib.error ?? lib.dataProblem;
    if (text == null) return const SizedBox.shrink();
    final isError = status == null;
    return Material(
      color: isError ? const Color(0xFF5A1F1F) : AppColors.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(children: [
          if (!isError)
            const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
          else
            const Icon(Icons.error_outline, size: 16),
          const SizedBox(width: 10),
          Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
          if (isError)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.close, size: 16),
              onPressed: lib.clearError,
            ),
        ]),
      ),
    );
  }
}

/// Shown while songs are ticked: edit them together, add to a playlist, queue them.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar();

  @override
  Widget build(BuildContext context) {
    final sel = context.watch<SelectionModel>();
    if (!sel.active) return const SizedBox.shrink();
    // Esc cancels the selection, like the ✕ (0.1.48).
    return EscapeCancels(onCancel: sel.clear, child: _bar(context, sel));
  }

  Widget _bar(BuildContext context, SelectionModel sel) {
    if (sel.kind != SelectKind.songs) return _GroupSelectionBar(sel: sel);
    final lib = context.read<LibraryModel>();
    // The ticked songs as Track objects (ids that no longer exist are skipped). Worked out
    // fresh at each button press so it's never stale.
    List<Track> picked() => [for (final id in sel.ids) lib.byId(id)].whereType<Track>().toList();

    return SelectionBar(
      label: '${sel.count} selected',
      onClear: sel.clear,
      oneLine: false,
      actions: [
            IconButton(
              tooltip: 'Edit details',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final saved = await showEditDetails(context, picked());
                if (saved) sel.clear();
              },
            ),
            IconButton(
              tooltip: 'Add to playlist',
              icon: const Icon(Icons.playlist_add),
              onPressed: () async {
                await showAddToPlaylist(context, picked());
                sel.clear();
              },
            ),
            IconButton(
              tooltip: 'Move to Books',
              icon: const Icon(Icons.menu_book_outlined),
              onPressed: () async {
                final ids = [for (final t in picked()) t.id];
                await lib.setIsBook(ids, true);
                sel.clear();
                // Undo sets the override back to null ("decide automatically"), not to false.
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text('Moved ${ids.length} to Books'),
                    action: SnackBarAction(label: 'Undo', onPressed: () => lib.setIsBook(ids, null)),
                  ));
                }
              },
            ),
            IconButton(
              tooltip: 'Add to queue',
              icon: const Icon(Icons.queue_music),
              onPressed: () async {
                final player = context.read<PlayerModel>();
                // One at a time, in the order they appear in the selection.
                for (final t in picked()) {
                  await player.addToQueue(t);
                }
                sel.clear();
              },
            ),
            // From the music server: Download… / Remove downloads (0.2.3).
            for (final o in downloadOptions(context,
                [for (final t in picked()) DownloadItem.track(t, book: lib.bookOfTrack(t.id) != null)]))
              IconButton(
                key: ValueKey('selection-${o.key}'),
                tooltip: o.label.replaceAll('…', ''),
                icon: Icon(o.icon),
                onPressed: () async {
                  await o.run();
                  sel.clear();
                },
              ),
      ],
    );
  }
}

/// Shown while albums or audiobooks are ticked: tick them all, or edit them together.
class _GroupSelectionBar extends StatelessWidget {
  final SelectionModel sel;
  const _GroupSelectionBar({required this.sel});

  Future<void> _edit(BuildContext context) async {
    final lib = context.read<LibraryModel>();
    bool saved;
    if (sel.kind == SelectKind.albums) {
      final albums = [for (final k in sel.ids) lib.albumByKey(k)].whereType<Album>().toList();
      if (albums.isEmpty) return;
      saved = await showEditDetails(
        context,
        [for (final a in albums) ...a.tracks],
        album: albums.length == 1,
        albumCount: albums.length,
      );
    } else {
      final books = [for (final id in sel.ids) lib.bookById(id)].whereType<Book>().toList();
      if (books.isEmpty) return;
      saved = await showEditBooks(context, books);
    }
    if (saved) sel.clear();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final albums = sel.kind == SelectKind.albums;
    final lib = context.read<LibraryModel>();
    final playlists = context.watch<PlaylistsModel>();
    final pickedAlbums = albums ? [for (final k in sel.ids) lib.albumByKey(k)].whereType<Album>().toList() : <Album>[];
    final pickedBooks = albums ? <Book>[] : [for (final id in sel.ids) lib.bookById(id)].whereType<Book>().toList();
    // The heart removes them from favourites only when every one is already a favourite.
    final allFavourite = albums
        ? pickedAlbums.isNotEmpty && pickedAlbums.every(playlists.isFavouriteAlbum)
        : pickedBooks.isNotEmpty && pickedBooks.every(playlists.isFavouriteBook);
    final n = sel.count;
    final noun = albums ? (n == 1 ? 'album' : 'albums') : (n == 1 ? 'book' : 'books');
    return SelectionBar(
      label: '$n $noun selected',
      onClear: sel.clear,
      verticalPadding: 4,
      actions: [
            if (sel.canSelectAll) TextButton(onPressed: sel.selectScope, child: const Text('Select all')),
            IconButton(
              key: const ValueKey('favourite-selected'),
              tooltip: allFavourite ? 'Remove from favourites' : 'Add to favourites',
              icon: Icon(allFavourite ? Icons.favorite : Icons.favorite_border, color: allFavourite ? accent : null),
              onPressed: () {
                if (albums) {
                  playlists.setFavouriteAlbums(pickedAlbums, !allFavourite);
                } else {
                  playlists.setFavouriteBooks(pickedBooks, !allFavourite);
                }
                sel.clear();
              },
            ),
            Builder(
              builder: (context) => IconButton(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert),
                onPressed: () {
                  final box = context.findRenderObject() as RenderBox;
                  final actions = albums ? albumActions(context, pickedAlbums) : bookActions(context, pickedBooks);
                  showQuickActions(context, box.localToGlobal(box.size.center(Offset.zero)), actions);
                },
              ),
            ),
            const SizedBox(width: 4),
            FilledButton.icon(
              key: const ValueKey('edit-selected'),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text('Edit $noun'),
              onPressed: () => _edit(context),
            ),
      ],
    );
  }
}

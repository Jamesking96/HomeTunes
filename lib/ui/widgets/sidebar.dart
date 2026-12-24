// The computer's left-hand sidebar (moved out of shell.dart on 1 Oct, user's request: "the left
// hand side bar can be scaled and hidden away by dragging or a click of a button").
//
// * Drag its right edge to make it wider or narrower (180–420 px; remembered in settings.json).
// * Drag it narrower than that, click the fold button at the top, or double-click the edge, and it
//   folds down to a strip of icons (with tooltips); the same button or a drag opens it again.
// * Under the tabs: Liked Songs, Favourite audiobooks and Favourite videos, then the quick links
//   (things added with "Add to sidebar"; right-click or long-press one to remove it), then the
//   playlists.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/library_model.dart';
import '../../state/playlists_model.dart';
import '../nav.dart';
import '../profiles/profile_ui.dart' show ProfileButton, profilesOf;
import '../theme.dart';
import 'download_ui.dart' show downloadsOf;
import 'quick_links.dart';
import '../../state/settings/settings_groups.dart' as prefs;

class Sidebar extends StatefulWidget {
  const Sidebar({super.key});

  /// Width when folded down to its icons.
  static const foldedWidth = 64.0;

  /// A drag that ends narrower than this folds it.
  static const foldBelow = 130.0;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  /// The width while the edge is being dragged (null otherwise).
  double? _drag;
  double _pressedX = 0, _startWidth = 0;

  void _toggle(LibraryModel lib) => lib.setSidebar(folded: !lib.settings.layout.sidebarFolded);

  @override
  Widget build(BuildContext context) {
    final lib = context.read<LibraryModel>();
    final (saved, folded) = context.select<prefs.LayoutSettings, (double, bool)>((s) => (s.sidebarWidth, s.sidebarFolded));
    final width = _drag ?? (folded ? Sidebar.foldedWidth : saved);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      // Material (not a plain coloured box) so the list's hover / tap highlights can paint on it.
      Material(
        color: AppColors.bg,
        child: AnimatedContainer(
          key: const ValueKey('sidebar'),
          duration: _drag == null ? const Duration(milliseconds: 160) : Duration.zero,
          curve: Curves.easeOut,
          width: width,
          child: ClipRect(
            child: LayoutBuilder(
              // Icons only below the smallest open width (also while it animates between the two).
              builder: (context, box) => _SidebarContent(
                iconsOnly: box.maxWidth < LibraryModel.sidebarMinWidth - 10,
                onToggle: () => _toggle(lib),
              ),
            ),
          ),
        ),
      ),
      // The edge: drag to resize, double-click to fold or open.
      MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          key: const ValueKey('sidebar-edge'),
          behavior: HitTestBehavior.opaque,
          onDoubleTap: () => _toggle(lib),
          // Measured from where the mouse was pressed, so the edge stays under it.
          onHorizontalDragDown: (d) {
            _pressedX = d.globalPosition.dx;
            _startWidth = width;
          },
          onHorizontalDragStart: (_) => setState(() => _drag = _startWidth),
          onHorizontalDragUpdate: (d) => setState(
            () => _drag = (_startWidth + d.globalPosition.dx - _pressedX)
                .clamp(Sidebar.foldedWidth, LibraryModel.sidebarMaxWidth),
          ),
          onHorizontalDragEnd: (_) {
            final w = _drag ?? width;
            setState(() => _drag = null);
            if (w < Sidebar.foldBelow) {
              lib.setSidebar(folded: true);
            } else {
              lib.setSidebar(width: w, folded: false);
            }
          },
          child: SizedBox(
            width: 7,
            child: Center(child: VerticalDivider(width: 1, color: AppColors.divider)),
          ),
        ),
      ),
    ]);
  }
}

class _SidebarContent extends StatelessWidget {
  const _SidebarContent({required this.iconsOnly, required this.onToggle});
  final bool iconsOnly;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) => _content(context, short: box.maxHeight < 880));

  /// [short] (24 Dec 2026, when Digital Books made it seven places): in a low window the places are closer
  /// together, so the quick links and playlists under them keep their room.
  Widget _content(BuildContext context, {required bool short}) {
    final nav = context.watch<AppNav>();
    final pl = context.watch<PlaylistsModel>();
    final links = context.watch<prefs.LayoutSettings>().quickLinks;
    final accent = Theme.of(context).colorScheme.primary;

    // One entry: a list row when open, an icon with a tooltip when folded.
    Widget entry({
      required String key,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool selected = false,
      Color? iconColour,
      bool dense = false,
    }) {
      final colour = iconColour ?? (selected ? AppColors.text : AppColors.textDim);
      if (iconsOnly) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Center(
            child: IconButton(
              key: ValueKey(key),
              tooltip: label,
              isSelected: selected,
              style: IconButton.styleFrom(backgroundColor: selected ? AppColors.faded(0.10) : null),
              icon: Icon(icon, color: colour),
              onPressed: onTap,
            ),
          ),
        );
      }
      return ListTile(
        key: ValueKey(key),
        dense: dense,
        visualDensity: short && !dense ? const VisualDensity(vertical: -3) : null,
        leading: Icon(icon, color: colour),
        title: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: dense
              ? null
              : TextStyle(fontWeight: FontWeight.w600, color: selected ? AppColors.text : AppColors.textDim),
        ),
        onTap: onTap,
      );
    }

    Widget tab(int i, IconData icon, String label) =>
        entry(key: 'sidebar-tab:$i', icon: icon, label: label, selected: nav.tab == i, onTap: () => nav.selectTab(i));

    final foldButton = IconButton(
      key: const ValueKey('sidebar-fold'),
      tooltip: iconsOnly ? 'Open the sidebar' : 'Fold the sidebar',
      icon: Icon(iconsOnly ? Icons.menu : Icons.menu_open, color: AppColors.textDim),
      onPressed: onToggle,
    );

    // With profiles on, whose things these are (and switching), at the top (Profiles, phase 1).
    final me = profilesOf(context)?.on == true ? const ProfileButton(size: 28) : null;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (iconsOnly) ...[
        Padding(padding: const EdgeInsets.fromLTRB(0, 14, 0, 6), child: Center(child: foldButton)),
        if (me != null) Center(child: me),
      ] else
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 4, 6),
          child: Row(children: [
            me ?? Icon(Icons.graphic_eq, color: accent),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'HomeTunes',
                maxLines: 1,
                overflow: TextOverflow.clip,
                softWrap: false,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
              ),
            ),
            foldButton,
          ]),
        ),
      tab(0, Icons.home, 'Home'),
      tab(1, Icons.search, 'Search'),
      tab(AppNav.libraryTab, Icons.library_music, 'Your Library'),
      tab(AppNav.booksTab, Icons.menu_book, 'Audiobooks'),
      tab(AppNav.comicsTab, Icons.collections_bookmark, 'Digital Books'),
      tab(AppNav.videosTab, Icons.video_library, 'Videos'),
      tab(AppNav.settingsTab, Icons.settings, 'Settings'),
      const Divider(height: 24),
      // Liked Songs and the playlists open on the Library tab; the favourites on their own tabs.
      entry(
        key: 'sidebar-liked',
        icon: Icons.favorite,
        iconColour: accent,
        label: 'Liked Songs',
        dense: true,
        onTap: () {
          nav.selectTab(AppNav.libraryTab);
          nav.openLiked();
        },
      ),
      entry(
        key: 'sidebar-favourite-books',
        icon: Icons.auto_stories,
        iconColour: accent,
        label: 'Favourite audiobooks',
        dense: true,
        onTap: () => nav.openView(AppNav.booksTab, AppNav.favouriteBooksView),
      ),
      entry(
        key: 'sidebar-favourite-videos',
        icon: Icons.movie,
        iconColour: accent,
        label: 'Favourite videos',
        dense: true,
        onTap: () => nav.openView(AppNav.videosTab, AppNav.favouriteVideosView),
      ),
      // Downloads from the servers (0.2.3), once there are any.
      if (downloadsOf(context, listen: true) case final dl? when dl.entries.isNotEmpty || dl.kept.isNotEmpty)
        entry(
          key: 'sidebar-downloads',
          icon: Icons.download_for_offline,
          iconColour: accent,
          label: dl.waiting.isEmpty ? 'Downloads' : 'Downloads (${dl.waiting.length})',
          dense: true,
          onTap: nav.openDownloads,
        ),
      // Quick links (0.1.64): albums, artists, audiobooks, collections, videos and playlists
      // pinned with "Add to sidebar". They scroll with the playlists so a long list never pushes
      // anything off.
      Expanded(
        child: ListView(children: [
          for (final link in links)
            QuickLinkMenu(
              link: link,
              child: entry(
                key: 'sidebar-link:${link.kindName}:${link.id}',
                icon: quickLinkIconFor(context, link),
                label: quickLinkLabel(context, link),
                dense: true,
                onTap: () => openQuickLink(context, link),
              ),
            ),
          if (links.isEmpty && !iconsOnly)
            Padding(
              key: const ValueKey('sidebar-links-hint'),
              padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
              child: Text(
                'Use the bookmark button on an album, artist, audiobook, playlist or video collection '
                'to add it here, or right-click a playlist below.',
                style: TextStyle(fontSize: 12, color: AppColors.textDim),
              ),
            ),
          if (!iconsOnly && pl.playlists.isNotEmpty) const Divider(height: 16),
          if (!iconsOnly)
            for (final p in pl.playlists)
              // Right-click / long-press: "Add to sidebar" pins it with the quick links.
              QuickLinkMenu(
                link: QuickLink(QuickLinkKind.playlist, p.id, p.name),
                child: ListTile(
                  key: ValueKey('sidebar-playlist:${p.id}'),
                  dense: true,
                  title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                  // Profiles, phase 4: a playlist someone shared with you.
                  trailing: p.isMine ? null : Tooltip(message: 'From ${p.ownerName}', child: Icon(Icons.group_outlined, size: 16, color: AppColors.textDim)),
                  onTap: () {
                    nav.selectTab(AppNav.libraryTab);
                    nav.openPlaylist(p);
                  },
                ),
              ),
        ]),
      ),
    ]);
  }
}

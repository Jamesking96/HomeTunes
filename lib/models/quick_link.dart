// A quick link in the sidebar (0.1.64): a shortcut to an album, artist, audiobook, video
// collection or video, under Liked Songs and the favourites.
//
// The user asked to add and remove more quick links there. They're added from an item's menu
// ("Add to sidebar": right-click or press and hold an album, audiobook, collection or video; the
// button on an artist's page) and removed the same way, or with a right-click on the link in
// the sidebar. They're kept in settings.json (LayoutSettings.quickLinks), in the order added.
// [label] is the name when it was added, shown if the item is no longer in the library.

enum QuickLinkKind { album, artist, book, collection, video, playlist, series, comic }

class QuickLink {
  const QuickLink(this.kind, this.id, this.label);

  final QuickLinkKind kind;

  /// An album's key, an artist's or collection's name, a book's, video's or playlist's id
  /// (playlists added 6 Oct, the user's request; the sidebar shows a playlist's current name, so
  /// a rename follows), an audiobook series' name (0.1.75), or a Digital Books series' key (0.2.37).
  final String id;
  final String label;

  /// A collection's name or key matches in any case ("Dune" and "dune": a film that had its own
  /// key while it shared its name has the name again, 10 Dec 2026).
  bool sameAs(QuickLinkKind k, String i) =>
      kind == k && (id == i || (k == QuickLinkKind.collection && id.trim().toLowerCase() == i.trim().toLowerCase()));

  Map<String, dynamic> toJson() => {'kind': kind.name, 'id': id, 'label': label};

  /// Null for anything that isn't a usable link (a damaged or unknown entry is skipped).
  static QuickLink? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = QuickLinkKind.values.asNameMap()[j['kind']];
    final id = j['id'], label = j['label'];
    if (kind == null || id is! String || id.isEmpty) return null;
    return QuickLink(kind, id, label is String && label.isNotEmpty ? label : id);
  }

  /// "Album", "Artist"… for tooltips and notices.
  String get kindName => switch (kind) {
        QuickLinkKind.album => 'Album',
        QuickLinkKind.artist => 'Artist',
        QuickLinkKind.book => 'Audiobook',
        QuickLinkKind.collection => 'Collection',
        QuickLinkKind.video => 'Video',
        QuickLinkKind.playlist => 'Playlist',
        QuickLinkKind.series => 'Series',
        QuickLinkKind.comic => 'Digital Book',
      };
}

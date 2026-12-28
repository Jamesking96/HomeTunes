// The download parts of the menus (0.2.3, step 3 of the Servers & Downloads plan), shared by the
// song, album, audiobook, playlist, video, collection and season menus and the selection bars:
// Download… (asks which copy: the original file or a smaller one, each time, as the user chose),
// Stop downloading, Remove download(s), Keep offline / Stop keeping offline, and Make it mine…
// (copies a downloaded file into one of your own folders), and for an audiobook Save to my
// audiobooks… (5 Nov 2026: downloads the whole book and saves it into one of your folders as
// Author / Series / Title with its cover and details). Everything goes through DownloadsModel
// (state/downloads_model.dart); when there isn't one (some tests), no options are offered.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/book.dart';
import '../../models/download.dart';
import '../../state/downloads_model.dart';
import '../../state/server_comics.dart' show remoteComicParts;
import '../../state/library_model.dart';
import '../nav.dart';
import '../../state/remote_books.dart' show isRemoteBookId;
import '../theme.dart';

/// The downloads, or null where the app doesn't provide them.
DownloadsModel? downloadsOf(BuildContext context, {bool listen = false}) =>
    Provider.of<DownloadsModel?>(context, listen: listen);

/// One download item in a menu.
class DownloadOption {
  final String key;
  final IconData icon;
  final String label;
  final Future<void> Function() run;
  const DownloadOption(this.key, this.icon, this.label, this.run);
}

/// What a menu offers for [items] (only server ones count). [keep]: the thing they're in, when
/// it can be kept offline as a whole (an album, a playlist, Liked Songs, a book, a collection, a
/// season). [books]: the audiobooks they are, for Save to my audiobooks….
List<DownloadOption> downloadOptions(
  BuildContext context,
  List<DownloadItem> items, {
  ({KeepKind kind, String key, String label})? keep,
  List<Book> books = const [],
}) {
  final dl = downloadsOf(context);
  final server = [for (final it in items) if (isServerDownloadId(it.id)) it];
  if (dl == null || server.isEmpty) return const [];
  final video = server.first.kind == DownloadKind.video;
  // Manga and comics have no copy to choose, so nothing is asked.
  final ask = server.first.kind == DownloadKind.comic ? '' : '…';
  final notYet = [for (final it in server) if (!dl.isDownloaded(it.id) && !dl.isPending(it.id)) it];
  final pending = [for (final it in server) if (dl.isPending(it.id)) it.id];
  final done = [for (final it in server) if (dl.isDownloaded(it.id)) it.id];
  final kept = keep != null && dl.isKept(keep.kind, keep.key);
  final n = server.length;
  final mine = n == 1 && done.length == 1 ? dl.entryOf(done.first) : null;
  // Temporary copies (0.2.4), here or still being saved: Keep makes them downloads.
  final temporary = [for (final it in server) if (dl.entryOf(it.id)?.isTemporary ?? false) it.id];
  final allTemporary = done.isNotEmpty && done.every(temporary.contains);
  return [
    if (temporary.isNotEmpty)
      DownloadOption('keep-copy', Icons.push_pin_outlined,
          temporary.length == 1 ? 'Keep this copy' : 'Keep ${temporary.length} temporary copies', () => dl.keepCopies(temporary)),
    if (notYet.isNotEmpty)
      DownloadOption('download', Icons.download_outlined,
          notYet.length == 1 && n == 1 ? 'Download$ask' : (notYet.length == n ? 'Download all $n$ask' : 'Download the other ${notYet.length}$ask'),
          () => startDownload(context, notYet)),
    if (pending.isNotEmpty)
      DownloadOption('download-stop', Icons.cancel_outlined,
          pending.length == 1 ? 'Stop downloading' : 'Stop downloading ${pending.length}', () => dl.remove(pending)),
    if (done.isNotEmpty)
      DownloadOption('download-remove', Icons.delete_outline,
          allTemporary
              ? (done.length == 1 ? 'Remove temporary copy' : 'Remove ${done.length} temporary copies')
              : (done.length == 1 ? 'Remove download' : 'Remove ${done.length} downloads'),
          () => removeDownloads(context, done)),
    if (keep != null)
      DownloadOption(kept ? 'keep-off' : 'keep-on', kept ? Icons.cloud_off_outlined : Icons.offline_pin_outlined,
          kept ? 'Stop keeping offline' : 'Keep offline$ask',
          () => toggleKeepOffline(context, keep, video: video, original: originalOnly([for (final it in server) it.id]))),
    // Whole audiobooks into your folders (5 Nov 2026).
    if (books.any((b) => SaveBooks.serverParts(b).isNotEmpty))
      books.every((b) => dl.isSavingBook(b.id))
          ? DownloadOption('save-book-stop', Icons.cancel_outlined, 'Stop saving to my audiobooks', () async {
              for (final b in books) {
                await dl.cancelSaveBook(b.id);
              }
            })
          : DownloadOption('save-book', Icons.drive_file_move_outline,
              books.length == 1 ? 'Save to my audiobooks…' : 'Save ${books.length} books to my audiobooks…',
              () => saveBooksToFolder(context, books))
    // One file (a song, a video). A book's file is saved with the rest of its book.
    else if (mine != null && dl.foldersFor(mine).isNotEmpty)
      DownloadOption('make-mine', Icons.drive_file_move_outline, mine.book ? 'Save to my audiobooks…' : 'Make it mine…',
          () => makeItMine(context, mine)),
  ];
}

/// Whether [id] is something from a server (only those can be downloaded).
bool isServerDownloadId(String id) => DownloadsModel.canDownload(id);

/// Audiobookshelf books (0.2.7) and manga and comics (0.2.38) only come as the original file (the
/// server doesn't make smaller copies), so there's no copy to choose.
bool originalOnly(Iterable<String> ids) => ids.isNotEmpty && ids.every((id) => isRemoteBookId(id) || remoteComicParts(id) != null);

/// The options as popup menu items whose value is the action (song rows).
List<PopupMenuEntry<VoidCallback>> downloadMenuItems(BuildContext context, List<DownloadItem> items,
    {({KeepKind kind, String key, String label})? keep}) {
  final opts = downloadOptions(context, items, keep: keep);
  if (opts.isEmpty) return const [];
  return [
    const PopupMenuDivider(),
    for (final o in opts)
      PopupMenuItem<VoidCallback>(
        key: ValueKey('menu-${o.key}'),
        value: () => o.run(),
        child: Row(children: [Icon(o.icon, size: 20), const SizedBox(width: 12), Flexible(child: Text(o.label))]),
      ),
  ];
}

/// A ⋮ button with just the download options (Liked Songs' app bar). Hidden when there are none.
class DownloadMenuButton extends StatelessWidget {
  final List<DownloadItem> Function() items;
  final ({KeepKind kind, String key, String label})? keep;

  /// The audiobook they are (5 Nov 2026: Save to my audiobooks…).
  final Book? book;
  const DownloadMenuButton({super.key, required this.items, this.keep, this.book});


  @override
  Widget build(BuildContext context) {
    downloadsOf(context, listen: true); // redraws as downloads change
    final opts = downloadOptions(context, items(), keep: keep, books: [?book]);
    if (opts.isEmpty) return const SizedBox.shrink();
    return PopupMenuButton<DownloadOption>(
      key: const ValueKey('download-menu'),
      tooltip: 'Downloads',
      icon: const Icon(Icons.download_for_offline_outlined),
      onSelected: (o) => o.run(),
      itemBuilder: (_) => [
        for (final o in opts)
          PopupMenuItem(
            key: ValueKey('menu-${o.key}'),
            value: o,
            child: Row(children: [Icon(o.icon, size: 20), const SizedBox(width: 12), Flexible(child: Text(o.label))]),
          ),
      ],
    );
  }
}

/// The bar along the top of a video's or a collection's picture while it downloads (27 Oct, the
/// user: "a bar at the top of each video or its collection if we are downloading the whole thing,
/// that shows the percentage of its download"). [ids]: the video, or every video in the
/// collection. Nothing when none of them is on its way. Only the bar redraws as it fills.
class DownloadProgressBar extends StatelessWidget {
  final Iterable<String> ids;
  final double height;
  const DownloadProgressBar({super.key, required this.ids, this.height = 4});

  @override
  Widget build(BuildContext context) {
    final dl = downloadsOf(context);
    if (dl == null) return const SizedBox.shrink();
    final list = ids.toList();
    return ListenableBuilder(
      listenable: dl,
      builder: (context, _) {
        final p = dl.progressOf(list);
        if (p == null) return const SizedBox.shrink();
        final pct = (p * 100).round();
        final running = dl.anyRunning(list);
        return Tooltip(
          message: running ? 'Downloading $pct%' : 'Waiting to download ($pct%)',
          child: Semantics(
            label: running ? 'Downloading, $pct percent' : 'Waiting to download',
            child: LinearProgressIndicator(
              key: const ValueKey('download-progress'),
              value: p,
              minHeight: height,
              color: running ? Theme.of(context).colorScheme.primary : Colors.white60,
              backgroundColor: Colors.black54,
            ),
          ),
        );
      },
    );
  }
}

/// [child] (a picture) with a [DownloadProgressBar] along its top (the TV's tiles).
class DownloadProgressOverlay extends StatelessWidget {
  final Iterable<String> ids;
  final Widget child;
  const DownloadProgressOverlay({super.key, required this.ids, required this.child});

  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.passthrough, children: [
        child,
        Positioned(left: 0, right: 0, top: 0, child: DownloadProgressBar(ids: ids, height: 5)),
      ]);
}

/// The mark on a manga or comic cover for what's downloaded ([ids]: the book, or every book in the
/// series): a cloud with a tick, and how many when it's only some. Nothing when none is; everything
/// in Digital Books is streamed, so that has no mark.
class DownloadedMark extends StatelessWidget {
  final List<String> ids;
  const DownloadedMark({super.key, required this.ids});

  @override
  Widget build(BuildContext context) {
    final dl = downloadsOf(context);
    if (dl == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: dl,
      builder: (context, _) {
        final n = ids.where(dl.isDownloaded).length;
        if (n == 0) return const SizedBox.shrink();
        final text = ids.length == 1 ? 'Downloaded' : (n == ids.length ? 'All downloaded' : '$n of ${ids.length} downloaded');
        return Tooltip(
          message: text,
          child: Container(
            key: const ValueKey('downloaded-mark'),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.cloud_done_outlined, size: 14, color: Colors.white, semanticLabel: text),
              if (n < ids.length)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 2),
                  child: ExcludeSemantics(child: Text('$n', style: const TextStyle(fontSize: 11, color: Colors.white))),
                ),
            ]),
          ),
        );
      },
    );
  }
}

/// What Download, Keep offline and temporary copies each do (27 Oct, the user: "be sure to add
/// the description of what download vs keep offline are somewhere so people can refer to it").
/// Shown from Settings › Downloads › Download or Keep offline? and the Downloads page.
const downloadHelp = <({String title, String text})>[
  (
    title: 'Download',
    text: 'Copies exactly what you chose onto this device, as it is now: one song or episode, or a '
        'whole album, playlist, season, collection or comic series. It then plays without the server. Anything the '
        'server adds to it later isn\'t downloaded.',
  ),
  (
    title: 'Keep offline',
    text: 'For an album, playlist, Liked Songs, audiobook, collection, season or comic series. Everything in it '
        'downloads now, and anything added to it later downloads by itself, so it stays complete. '
        'Remove one thing from it and that one is skipped from then on. Stop keeping it offline and '
        'you choose whether to keep what it downloaded.',
  ),
  (
    title: 'Both',
    text: 'Downloads stay until you remove them (episodes downloaded ahead go once watched). Each '
        'asks which copy you want: the original file, or a smaller one (audiobooks and comics are always the original).',
  ),
  (
    title: 'Temporary copies',
    text: 'Different again: with Save a copy while streaming on (Settings › Downloads › Temporary '
        'copies), whatever you play from a server is saved as it plays and cleared away by itself '
        'some days after you finish it. Keep this copy turns one into a normal download.',
  ),
];

/// The explainer, in a dialog.
Future<void> showDownloadHelp(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('download-help'),
        title: const Text('Download or Keep offline?'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final h in downloadHelp) ...[
                Text(h.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(h.text, style: TextStyle(color: AppColors.textDim)),
                const SizedBox(height: 14),
              ],
            ]),
          ),
        ),
        actions: [FilledButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Got it'))],
      ),
    );

/// Asks which copy, then downloads [items]. Says how many in a notice.
Future<void> startDownload(BuildContext context, List<DownloadItem> items) async {
  final dl = downloadsOf(context);
  if (dl == null || items.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final video = items.first.kind == DownloadKind.video;
  final bytes = items.fold<int>(0, (s, it) => s + (it.size ?? 0));
  final length = items.fold<Duration>(Duration.zero, (s, it) => s + it.length);
  final q = originalOnly([for (final it in items) it.id])
      ? const DownloadQuality.original()
      : await askDownloadQuality(context,
      video: video,
      what: items.length == 1 ? '"${items.first.title}"' : '${items.length} ${video ? 'videos' : 'songs'}',
      originalBytes: bytes > 0 ? bytes : null,
      length: length,
      sourceHeight: downloadItemsHeight(items));
  if (q == null) return;
  final added = dl.download(items, q);
  messenger?.showSnackBar(SnackBar(
    content: Text(added == 0
        ? 'Already downloaded'
        : added == 1
            ? 'Downloading "${items.first.title}"'
            : 'Downloading $added ${switch (items.first.kind) {
                DownloadKind.video => 'videos',
                DownloadKind.comic => 'books',
                DownloadKind.song => 'songs',
              }}'),
  ));
}

/// Removes downloads [ids], asking first when it's more than one.
Future<void> removeDownloads(BuildContext context, List<String> ids) async {
  final dl = downloadsOf(context);
  if (dl == null || ids.isEmpty) return;
  if (ids.length > 1) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${ids.length} downloads?'),
        content: const Text('They stay in your library and stream from the server again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true) return;
  }
  await dl.remove(ids);
}

/// Keep offline on (asks which copy first), or off (asks whether to keep what it downloaded).
Future<void> toggleKeepOffline(BuildContext context, ({KeepKind kind, String key, String label}) keep,
    {required bool video, bool original = false}) async {
  final dl = downloadsOf(context);
  if (dl == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (dl.isKept(keep.kind, keep.key)) {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Stop keeping "${keep.label}" offline?'),
        content: const Text('New things in it won\'t download by themselves any more.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              key: const ValueKey('keep-off-remove'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Also remove its downloads')),
          FilledButton(
              key: const ValueKey('keep-off-keep'),
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Keep its downloads')),
        ],
      ),
    );
    if (remove == null) return;
    await dl.setKept(keep.kind, keep.key, keep.label, false, removeDownloads: remove);
    return;
  }
  if (!context.mounted) return;
  final q = original
      ? const DownloadQuality.original()
      : await askDownloadQuality(context, video: video, what: '"${keep.label}"', keeping: true);
  if (q == null) return;
  await dl.setKept(keep.kind, keep.key, keep.label, true, quality: q);
  messenger?.showSnackBar(SnackBar(content: Text('"${keep.label}" is kept offline')));
}

/// Which copy to download: the original file, or a smaller one the server converts. Null when
/// cancelled. [keeping]: for Keep offline (said in the text).
Future<DownloadQuality?> askDownloadQuality(
  BuildContext context, {
  required bool video,
  required String what,
  int? originalBytes,
  Duration length = Duration.zero,
  bool keeping = false,
  int? sourceHeight,
}) =>
    showDialog<DownloadQuality>(
      context: context,
      builder: (ctx) => _QualityDialog(video: video, what: what, originalBytes: originalBytes, length: length, keeping: keeping, sourceHeight: sourceHeight),
    );

/// The copies offered: the original file, then the smaller ones (shared with the TV's panel).
List<DownloadQuality> downloadQualityChoices({required bool video}) => [
      DownloadQuality.original(video: video),
      for (final h in video ? DownloadQuality.videoHeights : DownloadQuality.audioBitrates)
        video ? DownloadQuality.videoHeight(h) : DownloadQuality.audioBitrate(h),
    ];

/// "Original file", "Smaller copy, 720p", "Smaller copy, 192 kbit/s MP3".
String downloadQualityLabel(DownloadQuality q, {required bool video}) => q.isOriginal
    ? 'Original file'
    : video
        ? 'Smaller copy, ${q.limit}p'
        : 'Smaller copy, ${q.limit} kbit/s MP3';

/// The tallest picture among [items] when every one's height is known (0.2.7), else null.
int? downloadItemsHeight(List<DownloadItem> items) {
  int? tallest;
  for (final it in items) {
    final h = it.height;
    if (h == null || h <= 0) return null;
    if (tallest == null || h > tallest) tallest = h;
  }
  return tallest;
}

/// About how much space [q] takes for things [length] long ("about 1.2 GB"), or null when
/// there's nothing to go on.
String? downloadSizeEstimate(DownloadQuality q, {Duration length = Duration.zero, int? originalBytes, int? sourceHeight}) {
  if (length <= Duration.zero && (q.isOriginal ? originalBytes == null : true)) return null;
  final b = q.estimate(length, originalBytes: originalBytes, sourceHeight: sourceHeight);
  return b <= 0 ? null : '${q.isOriginal && originalBytes != null ? '' : 'about '}${fileSizeText(b)}';
}

class _QualityDialog extends StatefulWidget {
  final bool video, keeping;
  final String what;
  final int? originalBytes, sourceHeight;
  final Duration length;
  const _QualityDialog(
      {required this.video, required this.what, this.originalBytes, required this.length, required this.keeping, this.sourceHeight});

  @override
  State<_QualityDialog> createState() => _QualityDialogState();
}

class _QualityDialogState extends State<_QualityDialog> {
  late DownloadQuality _q = DownloadQuality.original(video: widget.video);

  String? _size(DownloadQuality q) =>
      downloadSizeEstimate(q, length: widget.length, originalBytes: widget.originalBytes, sourceHeight: widget.sourceHeight);

  @override
  Widget build(BuildContext context) {
    final options = downloadQualityChoices(video: widget.video);
    String label(DownloadQuality q) => downloadQualityLabel(q, video: widget.video);
    return AlertDialog(
      title: Text(widget.keeping ? 'Keep ${widget.what} offline' : 'Download ${widget.what}'),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            widget.keeping
                ? 'Everything in it downloads now, and anything added later downloads by itself.'
                : 'The original is exactly what\'s on the server. A smaller copy is converted by the server '
                    'as it downloads, and takes less space.',
            style: TextStyle(fontSize: 13, color: AppColors.textDim),
          ),
          const SizedBox(height: 8),
          RadioGroup<DownloadQuality>(
            groupValue: _q,
            onChanged: (v) => setState(() => _q = v ?? _q),
            child: Column(children: [
              for (final q in options)
                RadioListTile<DownloadQuality>(
                  key: ValueKey('quality-${q.code}'),
                  value: q,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(label(q)),
                  subtitle: _size(q) == null ? null : Text(_size(q)!),
                ),
            ]),
          ),
          if (Platform.isAndroid && (downloadsOf(context)?.wifiOnly ?? false))
            Text('Downloads over Wi-Fi only (Settings › Downloads).',
                style: TextStyle(fontSize: 12, color: AppColors.textDim)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('quality-ok'),
          onPressed: () => Navigator.pop(context, _q),
          child: Text(widget.keeping ? 'Keep offline' : 'Download'),
        ),
      ],
    );
  }
}

/// Make it mine: copies download [e] into one of your folders (asking which when there are
/// several), so it's one of your own files from then on. An audiobook's file is saved with the
/// rest of its book ([saveBookToFolder]).
Future<void> makeItMine(BuildContext context, DownloadEntry e) async {
  final dl = downloadsOf(context);
  if (dl == null) return;
  if (e.book) {
    final b = context.read<LibraryModel>().bookOfTrack(e.id);
    if (b != null) return saveBooksToFolder(context, [b]);
  }
  final folders = dl.foldersFor(e);
  if (folders.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final kind = e.kind == DownloadKind.video ? 'video' : (e.book ? 'audiobook' : 'music');
  final folder = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text('Make "${e.title}" yours'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'A copy goes into your $kind folder and becomes one of your own files. The download is '
            'removed; the server still has it.',
            style: TextStyle(fontSize: 13, color: AppColors.textDim),
          ),
        ),
        for (final f in folders)
          SimpleDialogOption(
            key: ValueKey('make-mine:$f'),
            onPressed: () => Navigator.pop(ctx, f),
            child: Row(children: [const Icon(Icons.folder_outlined, size: 20), const SizedBox(width: 12), Expanded(child: Text(f))]),
          ),
      ],
    ),
  );
  if (folder == null) return;
  try {
    final to = await dl.makeItMine(e.id, folder);
    messenger?.showSnackBar(SnackBar(content: Text('Copied to $to')));
  } on FileSystemException catch (x) {
    messenger?.showSnackBar(SnackBar(
        content: Text('Couldn\'t copy it there${Platform.isAndroid ? ' (Android may not let HomeTunes write to that folder)' : ''}: ${x.message}')));
  }
}

/// Save to my audiobooks… (5 Nov 2026): asks which of your folders, then downloads what isn't
/// here yet and saves each whole book there (DownloadsModel.saveBook).
Future<void> saveBooksToFolder(BuildContext context, List<Book> chosen) async {
  final dl = downloadsOf(context);
  // Only books from a server: your own are in your folders already.
  final books = [for (final b in chosen) if (SaveBooks.serverParts(b).isNotEmpty) b];
  if (dl == null || books.isEmpty) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final folders = dl.bookFolders;
  if (folders.isEmpty) {
    messenger?.showSnackBar(SnackBar(
      content: const Text('Add an audiobook folder first: books are saved into it.'),
      action: SnackBarAction(
        label: 'Audiobook folders',
        onPressed: () => context.read<AppNav>().openSettings('audiobooks', setting: 'book-folders'),
      ),
    ));
    return;
  }
  final one = books.length == 1 ? books.single : null;
  final parts = [for (final b in books) ...SaveBooks.serverParts(b)];
  final missing = [for (final t in parts) if (!dl.isDownloaded(t.id)) t];
  final listening = missing.fold<Duration>(Duration.zero, (a, t) => a + t.duration);
  final where = one == null ? 'Author / Series / Title' : SaveBooks.bookFolderNames(one).join(' / ');
  final folder = await showDialog<String>(
    context: context,
    builder: (ctx) => SimpleDialog(
      key: const ValueKey('save-book-dialog'),
      title: Text(one == null ? 'Save ${books.length} books to your audiobooks' : 'Save "${one.title}" to your audiobooks'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            [
              if (missing.isNotEmpty)
                'HomeTunes downloads ${missing.length == parts.length ? (one == null ? 'them' : 'it') : 'the ${missing.length} files not here yet'}'
                    '${listening > Duration.zero ? ' (${formatLong(listening)} of listening)' : ''}, then',
              '${missing.isEmpty ? 'A' : 'a'} copy goes into the folder you pick, as $where, with '
                  '${one == null ? 'their' : 'its'} cover and details. Where you\'d got to comes with '
                  '${one == null ? 'them' : 'it'}. The server still has ${one == null ? 'them' : 'it'}.',
            ].join(' '),
            style: TextStyle(fontSize: 13, color: AppColors.textDim),
          ),
        ),
        for (final f in folders)
          SimpleDialogOption(
            key: ValueKey('save-book:$f'),
            onPressed: () => Navigator.pop(ctx, f),
            child: Row(children: [const Icon(Icons.folder_outlined, size: 20), const SizedBox(width: 12), Expanded(child: Text(f))]),
          ),
      ],
    ),
  );
  if (folder == null) return;
  var saved = 0, waiting = 0;
  String? lastPath;
  try {
    for (final b in books) {
      final to = await dl.saveBook(b, folder);
      to == null ? waiting++ : saved++;
      lastPath = to ?? lastPath;
    }
    messenger?.showSnackBar(SnackBar(
        content: Text(one != null
            ? (lastPath != null ? '"${one.title}" is saved in $lastPath' : 'Downloading "${one.title}". It\'s saved into $folder once it\'s all here.')
            : [
                if (saved > 0) '$saved saved in $folder.',
                if (waiting > 0) '$waiting downloading; each is saved there once it\'s all here.',
              ].join(' '))));
  } on FileSystemException catch (x) {
    messenger?.showSnackBar(SnackBar(
        content: Text('Couldn\'t save it there${Platform.isAndroid ? ' (Android may not let HomeTunes write to that folder)' : ''}: ${x.message}')));
  }
}

/// "Saving to your audiobooks: 3 of 12 files here" with a bar, while book [b] waits for its files
/// (5 Nov 2026, on the book's page). Nothing otherwise.
class BookSaveStatus extends StatelessWidget {
  final Book b;
  const BookSaveStatus({super.key, required this.b});

  @override
  Widget build(BuildContext context) {
    final dl = downloadsOf(context, listen: true);
    final to = dl?.savingBookTo(b.id);
    if (dl == null || to == null) return const SizedBox.shrink();
    final parts = SaveBooks.serverParts(b);
    final here = parts.where((t) => dl.isDownloaded(t.id)).length;
    final failed = parts.any((t) => dl.entryOf(t.id)?.state == DownloadState.failed);
    return Padding(
      key: const ValueKey('book-save-status'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(
          failed
              ? 'Saving to $to: a file couldn\'t download. Try again on the Downloads page.'
              : 'Saving to $to: $here of ${parts.length} ${parts.length == 1 ? 'file' : 'files'} here',
          style: TextStyle(fontSize: 12, color: failed ? Colors.orangeAccent : AppColors.textDim),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 260,
          child: LinearProgressIndicator(value: parts.isEmpty ? null : here / parts.length, minHeight: 3),
        ),
      ]),
    );
  }
}

// The frame of the TV's pages (0.2.0, step 3 of the TV interface; mockup "Album page"): a big
// header (the picture, what it is, the title, a line or two of details and the buttons) and then
// one big row per song, chapter or episode, scrolling up under it. Album, artist, playlist,
// book, series and video collection pages are all made of these (tv_pages.dart,
// tv_book_pages.dart, tv_collection_page.dart).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../nav.dart';
import '../theme.dart';
import 'tv_browse.dart';
import 'tv_nav.dart';
import 'tv_widgets.dart';

/// The hints on a page: what OK and holding OK do on its rows.
const tvPageHints = <TvHint>[('OK', 'Play'), ('Hold OK', 'Options'), ('Back', 'Go back')];

/// Sets the hint bubble's words for the tab this page was opened in, while it's the page showing.
class TvPageHintsHere extends StatefulWidget {
  const TvPageHintsHere({super.key, this.hints = tvPageHints, required this.child});
  final List<TvHint> hints;
  final Widget child;

  @override
  State<TvPageHintsHere> createState() => _TvPageHintsHereState();
}

class _TvPageHintsHereState extends State<TvPageHintsHere> {
  // The tab it was opened in (worked out once: the page stays in that tab).
  late final int _tab = Provider.of<AppNav?>(context, listen: false)?.tab ?? 0;

  @override
  Widget build(BuildContext context) => TvPageHints(tab: _tab, hints: widget.hints, child: widget.child);
}

/// A page: [header] at the top, then [items] as rows of [itemHeight], scrolling together.
class TvDetailPage<T> extends StatelessWidget {
  const TvDetailPage({
    super.key,
    required this.header,
    required this.items,
    required this.itemBuilder,
    this.itemHeight = 52,
    this.hints = tvPageHints,
    this.startAt,
    this.nav,
  });

  /// Its id for the remote's connections (tv_nav.dart).
  final String? nav;

  /// The item focused when the page opens (0.2.8).
  final int? startAt;

  final Widget header;
  final List<T> items;
  final Widget Function(BuildContext context, T item, int index, FocusNode node) itemBuilder;
  final double itemHeight;
  final List<TvHint> hints;

  @override
  Widget build(BuildContext context) {
    final page = _page();
    return nav == null ? page : TvNavPage(id: nav!, child: page);
  }

  Widget _page() {
    return TvPageHintsHere(
      hints: hints,
      child: Material(
        color: AppColors.bg,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(TvStyle.sideMargin, TvStyle.topMargin, 20, TvStyle.bottomMargin),
          child: TvAzGrid<T>(
            items: items,
            itemHeight: itemHeight,
            header: header,
            startAt: startAt,
            itemBuilder: (context, item, i, node, w) => SizedBox(width: w, child: itemBuilder(context, item, i, node)),
          ),
        ),
      ),
    );
  }
}

/// What a page shows when the thing it's for has gone (renamed, rescanned away).
class TvMissingPage extends StatelessWidget {
  const TvMissingPage({super.key, required this.icon, required this.title});
  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) => TvPageHintsHere(
        hints: const [('Back', 'Go back')],
        child: Material(color: AppColors.bg, child: TvEmpty(icon: icon, title: title)),
      );
}

/// The top of a page: [picture] at [pictureWidth] (its shape from [aspectRatio]; round when
/// [round]), then [kind] ("ALBUM"), [title], the [lines] under it, [buttons] in a row, and
/// [below] (a progress bar, a description).
class TvDetailHeader extends StatelessWidget {
  const TvDetailHeader({
    super.key,
    required this.picture,
    required this.kind,
    required this.title,
    this.lines = const [],
    this.buttons = const [],
    this.below,
    this.pictureWidth = 168,
    this.aspectRatio = 1,
    this.round = false,
    this.after,
  });

  final Widget picture;
  final String kind, title;
  final List<String> lines;
  final List<Widget> buttons;
  final Widget? below;
  final double pictureWidth, aspectRatio;
  final bool round;

  /// Under the whole header, before the rows: a row of albums, the season tabs, a heading.
  final Widget? after;

  @override
  Widget build(BuildContext context) {
    final height = pictureWidth / aspectRatio;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(round ? pictureWidth : 14),
            child: SizedBox(width: pictureWidth, height: height, child: picture),
          ),
          const SizedBox(width: 28),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const SizedBox(height: 4),
              Text(kind.toUpperCase(),
                  style: TextStyle(fontSize: 12, letterSpacing: 1.4, fontWeight: FontWeight.w600, color: AppColors.textDim)),
              const SizedBox(height: 4),
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 32, height: 1.15, fontWeight: FontWeight.w700, color: Colors.white)),
              for (final l in lines)
                if (l.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(l, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: AppColors.textDim)),
                  ),
              if (buttons.isNotEmpty) ...[
                const SizedBox(height: 16),
                TvNavZone(id: 'buttons', child: Wrap(spacing: 12, runSpacing: 10, children: buttons)),
              ],
              if (below != null) ...[const SizedBox(height: 14), TvNavZone(id: 'description', child: below!)],
            ]),
          ),
        ]),
        if (after != null) ...[const SizedBox(height: 18), after!],
      ]),
    );
  }
}

/// A round button with only an icon (the heart, More), named for the remote's screen reader.
class TvIconButton extends StatelessWidget {
  const TvIconButton({super.key, required this.icon, required this.label, required this.onPressed, this.on = false, this.focusNode});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  /// Shown in the accent colour (a favourite).
  final bool on;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return TvNavItem.wrap(TvNavItem.idFor(key, icon), TvPressable(
      onPressed: onPressed,
      focusNode: focusNode,
      semanticLabel: label,
      builder: (context, focused) => TvFocusFrame(
        focused: focused,
        grow: false,
        radius: 999,
        child: Container(
          width: 36,
          height: 36,
          color: focused ? Colors.white : AppColors.surfaceHigh,
          child: Icon(icon, size: 20, color: on ? AppColors.accent : (focused ? const Color(0xFF101114) : AppColors.text)),
        ),
      ),
    ));
  }
}

/// A heading between rows ("Disc 2", "Chapters", "Season 1"): not something the remote stops on.
class TvListHeading extends StatelessWidget {
  const TvListHeading(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(text, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.textDim)),
      );
}

/// A short description under a header, folded to a few lines. When it doesn't fit, the remote
/// can move onto it and OK shows all of it (0.2.5: the rest couldn't be read on the TV).
class TvDescription extends StatelessWidget {
  const TvDescription(this.text, {super.key, this.lines = 3, this.title});
  final String text;
  final int lines;

  /// The heading over the whole text (the collection's or book's name).
  final String? title;

  static TextStyle get _style => TextStyle(fontSize: 14, height: 1.35, color: AppColors.text.withValues(alpha: 0.85));

  @override
  Widget build(BuildContext context) {
    final body = text.trim();
    return LayoutBuilder(builder: (context, c) {
      final painter = TextPainter(
        text: TextSpan(text: body, style: _style),
        maxLines: lines,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: c.maxWidth);
      final folded = Text(body, maxLines: lines, overflow: TextOverflow.ellipsis, style: _style);
      if (!painter.didExceedMaxLines) return folded;
      return TvPressable(
        key: const ValueKey('tv-description'),
        semanticLabel: 'Read all of the description',
        onPressed: () => showTvText(context, title: title ?? 'Description', text: body),
        builder: (context, focused) => AnimatedContainer(
          duration: TvStyle.animation,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: focused ? AppColors.surfaceHigh : Colors.transparent,
            border: Border.all(color: focused ? AppColors.accent : Colors.transparent, width: 2),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            folded,
            if (focused)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('OK to read it all', style: TextStyle(fontSize: 12, color: AppColors.textDim)),
              ),
          ]),
        ),
      );
    });
  }
}

/// A panel with [text] in full, scrolled with ↑ ↓; Back or Close puts it away.
Future<void> showTvText(BuildContext context, {required String title, required String text}) => showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0xA8050608),
      pageBuilder: (context, _, _) => Center(
        child: Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620, maxHeight: 420),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 12),
                Flexible(child: _TvScrollingText(text)),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: TvButton(label: 'Close', autofocus: true, onPressed: () => Navigator.of(context).pop()),
                ),
              ]),
            ),
          ),
        ),
      ),
    );

/// Long text the remote's ↑ ↓ scroll while the Close button under it has focus.
class _TvScrollingText extends StatefulWidget {
  const _TvScrollingText(this.text);
  final String text;

  @override
  State<_TvScrollingText> createState() => _TvScrollingTextState();
}

class _TvScrollingTextState extends State<_TvScrollingText> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _by(120),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _by(-120),
      },
      child: SingleChildScrollView(
        controller: _scroll,
        child: Text(widget.text, style: TextStyle(fontSize: 16, height: 1.45, color: AppColors.text)),
      ),
    );
  }

  void _by(double d) {
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    _scroll.animateTo((p.pixels + d).clamp(p.minScrollExtent, p.maxScrollExtent), duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
  }
}

/// A thin bar showing how far through something you are.
class TvProgressBar extends StatelessWidget {
  const TvProgressBar(this.value, {super.key, this.width = 320});
  final double value;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: value.clamp(0.0, 1.0),
            minHeight: 4,
            color: AppColors.accent,
            backgroundColor: const Color(0xFF4A4E57),
          ),
        ),
      );
}

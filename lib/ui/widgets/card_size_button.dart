// The card-size button beside Sort / Filter on the Library, Audiobooks and Videos pages
// (14 Dec 2026): Automatic or one of five sizes, the current one ticked. Also in Settings ›
// Music, Audiobooks and Videos (CardSizeTile). Each page and each device keeps its own.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../state/settings/settings_groups.dart' as prefs;
import '../screens/settings/settings_widgets.dart' show ChoiceTile;
import 'turn_full_screen.dart' show phoneSideOf;

class CardSizeButton extends StatelessWidget {
  const CardSizeButton({super.key, required this.page});
  final prefs.CardPage page;

  @override
  Widget build(BuildContext context) {
    final layout = context.watch<prefs.LayoutSettings>();
    final now = layout.cardSize(page);
    return PopupMenuButton<prefs.CardSize>(
      key: ValueKey('card-size-${page.name}'),
      tooltip: 'Card size: ${now.label}',
      icon: const Icon(Icons.photo_size_select_large),
      initialValue: now,
      onSelected: (s) => layout.setCardSize(page, s),
      itemBuilder: (_) => [
        for (final s in prefs.CardSize.values)
          PopupMenuItem(
            key: ValueKey('card-size-${page.name}-${s.name}'),
            value: s,
            child: Row(children: [
              SizedBox(width: 28, child: s == now ? const Icon(Icons.check, size: 18) : null),
              Text(s.label),
            ]),
          ),
      ],
    );
  }
}

/// Settings' Card size row for [page].
class CardSizeTile extends StatelessWidget {
  const CardSizeTile({super.key, required this.page, required this.what});
  final prefs.CardPage page;

  /// What the cards are ("albums and artists", "books", "videos").
  final String what;

  @override
  Widget build(BuildContext context) {
    final layout = context.watch<prefs.LayoutSettings>();
    final now = layout.cardSize(page);
    return ChoiceTile<prefs.CardSize>(
      key: ValueKey('card-size-tile-${page.name}'),
      title: 'Card size',
      subtitle: now == prefs.CardSize.auto
          ? 'The $what grow to fill each row (up to 8 across). Just for this device.'
          : phoneSideOf(context) != null
              ? 'Sized to this phone\'s screen: ${prefs.phoneCardsAcross(page, now)} across when it\'s upright. Just for this device.'
              : 'The $what keep this size, so a bigger window fits more across. Just for this device.',
      value: now,
      options: prefs.CardSize.values,
      label: (s) => s.label,
      onChanged: (s) => layout.setCardSize(page, s),
    );
  }
}

/// [page]'s card size on this device (Automatic where there are no settings, in some tests).
prefs.CardSize cardSizeOf(BuildContext context, prefs.CardPage page) =>
    Provider.of<prefs.LayoutSettings?>(context)?.cardSize(page) ?? prefs.CardSize.auto;

/// How many of [page]'s cards go across [width]. On a phone the cards are a share of its screen
/// (23 Dec 2026); elsewhere about 190 px each (videos 250 px) at the usual size.
int cardColumnsOf(BuildContext context, prefs.CardPage page, double width) {
  final size = cardSizeOf(context, page);
  final side = phoneSideOf(context);
  if (side != null) return prefs.phoneCardColumns(width, side, page, size);
  final videos = page == prefs.CardPage.videos;
  return prefs.cardColumns(width, videos ? 250 : 190, size, autoMin: videos ? 1 : 2);
}

/// How many Library cards (albums, artists) go across [width].
int libraryColumns(BuildContext context, double width) => cardColumnsOf(context, prefs.CardPage.library, width);

/// A Library grid across [width]: its card size, each card [aspect] (width / height) as before but
/// never too short for its picture plus [text] px of lines under it (small sizes, 14 Dec 2026).
SliverGridDelegateWithFixedCrossAxisCount libraryGrid(BuildContext context, double width, {required double aspect, required double text}) {
  final cols = libraryColumns(context, width);
  final itemWidth = (width - 16) / cols;
  final lines = MediaQuery.textScalerOf(context).scale(text);
  return SliverGridDelegateWithFixedCrossAxisCount(
    crossAxisCount: cols,
    mainAxisExtent: (itemWidth / aspect) > itemWidth + lines ? itemWidth / aspect : itemWidth + lines,
  );
}

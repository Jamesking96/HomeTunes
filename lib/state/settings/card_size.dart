// Card size for the Library, Audiobooks, Videos and (24 Dec) Digital Books grids (14 Dec 2026). The user: "I want to have
// controls on how many listings of videos, audiobooks and in my library (for music), each having
// its own option separately", as a card size: Automatic (as before: the cards grow to fill the
// row, at most 8 across) or one of five fixed sizes, where the cards keep their size and a big
// screen fits more across. Each device keeps its own (LayoutSettings, device scope). Plain Dart,
// tested in test/card_size_test.dart.
import 'dart:math' as math;

/// Which grids a size is for.
enum CardPage {
  library('Library'),
  audiobooks('Audiobooks'),
  videos('Videos'),
  comics('Digital Books');

  const CardPage(this.label);
  final String label;
}

enum CardSize {
  auto('Automatic', 1),
  extraSmall('Extra small', 0.6),
  small('Small', 0.8),
  medium('Medium', 1),
  large('Large', 1.3),
  extraLarge('Extra large', 1.7);

  const CardSize(this.label, this.factor);
  final String label;

  /// The card's width against the page's usual one.
  final double factor;

  static CardSize named(Object? name) => CardSize.values.where((s) => s.name == name).firstOrNull ?? CardSize.auto;
}

/// How many cards go across [width]. [base] is the page's usual card width (190 px albums and
/// books, 250 px videos). Automatic is the old rule: as many as fit, between [autoMin] and
/// [autoMax]; a fixed size keeps the card about [base] × its factor wide, up to [fixedMax] across.
int cardColumns(double width, double base, CardSize size, {int autoMin = 2, int autoMax = 8, int fixedMax = 24}) {
  if (size == CardSize.auto) return (width / base).floor().clamp(autoMin, autoMax);
  return math.max(1, (width / (base * size.factor)).floor()).clamp(1, fixedMax);
}

/// How many cards go across an upright phone (23 Dec 2026, the user: "the image sizes … seem all a
/// bit big for mobile, let's see if we can have the size be proportionate to the screen's
/// resolution"). The usual widths above are for a computer; on a phone they gave one or two huge
/// cards, and several sizes looked the same.
int phoneCardsAcross(CardPage page, CardSize size) => switch (size) {
      CardSize.auto => page == CardPage.videos ? 2 : 3,
      CardSize.extraSmall => 5,
      CardSize.small => 4,
      CardSize.medium => 3,
      CardSize.large => 2,
      CardSize.extraLarge => 1,
    };

/// How many cards go across [width] on a phone whose shorter side is [side]: each card is a share
/// of the screen, so it looks the same on a small phone and a big one, and turning the phone
/// sideways fits more of the same size.
int phoneCardColumns(double width, double side, CardPage page, CardSize size) =>
    math.max(1, (width / side * phoneCardsAcross(page, size)).round());

/// A TV grid's tile width for [size] (Automatic: the screen's usual [base]).
double tvTileWidth(double base, CardSize size) => base * size.factor;

// Card size for the Library, Audiobooks and Videos grids (14 Dec 2026): Automatic keeps the old
// rule (fill the row, at most 8 across); a fixed size keeps the card's width, so a wide window
// fits more; each page has its own, saved in settings.json; the page's button and Settings change it.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/state/settings/setting.dart';
import 'package:hometunes/state/settings/settings_groups.dart';
import 'package:hometunes/ui/widgets/card_size_button.dart';
import 'package:provider/provider.dart';

void main() {
  test('Automatic is the old rule; fixed sizes keep the card width', () {
    // The old rule: one per 190 px, 2 to 8.
    expect(cardColumns(380, 190, CardSize.auto), 2);
    expect(cardColumns(1000, 190, CardSize.auto), 5);
    expect(cardColumns(2200, 190, CardSize.auto), 8);
    expect(cardColumns(100, 250, CardSize.auto, autoMin: 1), 1);
    // A big window fits more at a fixed size.
    expect(cardColumns(2200, 190, CardSize.medium), 11);
    expect(cardColumns(2200, 190, CardSize.extraSmall), 19);
    expect(cardColumns(2200, 190, CardSize.extraLarge), 6);
    // Never fewer than one.
    expect(cardColumns(200, 190, CardSize.extraLarge), 1);
    // Smaller sizes never fit fewer than bigger ones.
    for (final w in const <double>[360, 800, 1400, 2200, 3800]) {
      var last = 999;
      for (final s in [CardSize.extraSmall, CardSize.small, CardSize.medium, CardSize.large, CardSize.extraLarge]) {
        final n = cardColumns(w, 190, s);
        expect(n, lessThanOrEqualTo(last));
        last = n;
      }
    }
    expect(tvTileWidth(132, CardSize.auto), 132);
    expect(tvTileWidth(132, CardSize.large), closeTo(171.6, 0.01));
  });

  test('on a phone the cards are a share of its screen, and every size differs', () {
    const sizes = [CardSize.extraSmall, CardSize.small, CardSize.medium, CardSize.large, CardSize.extraLarge];
    for (final side in const <double>[320, 360, 411, 480]) {
      for (final page in CardPage.values) {
        expect([for (final s in sizes) phoneCardColumns(side, side, page, s)], [5, 4, 3, 2, 1]);
        // An artist page's grid is 16 px narrower: the same number across.
        expect([for (final s in sizes) phoneCardColumns(side - 16, side, page, s)], [5, 4, 3, 2, 1]);
      }
      expect(phoneCardColumns(side, side, CardPage.library, CardSize.auto), 3);
      expect(phoneCardColumns(side, side, CardPage.audiobooks, CardSize.auto), 3);
      expect(phoneCardColumns(side, side, CardPage.videos, CardSize.auto), 2);
    }
    // On its side: more of about the same size.
    expect(phoneCardColumns(914, 411, CardPage.library, CardSize.medium), 7);
  });

  testWidgets('phones, tablets and computers each get their own rule', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    Future<int> across(Size size) async {
      tester.view.physicalSize = size;
      late int n;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          n = cardColumnsOf(context, CardPage.videos, size.width);
          return const SizedBox();
        }),
      ));
      return n;
    }

    expect(await across(const Size(411, 914)), 2);
    expect(await across(const Size(800, 1280)), 3); // a tablet: as before
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(await across(const Size(411, 914)), 1); // a narrow PC window: as before
    debugDefaultTargetPlatformOverride = null;
  });

  test('each page keeps its own size, saved and read back; Automatic isn\'t written', () {
    final layout = LayoutSettings();
    layout.cardSizes[CardPage.library] = CardSize.small;
    layout.cardSizes[CardPage.videos] = CardSize.extraLarge;
    final out = <String, dynamic>{};
    layout.writeTo(out);
    expect(out['libraryCardSize'], 'small');
    expect(out['videosCardSize'], 'extraLarge');
    expect(out.containsKey('booksCardSize'), isFalse);
    final again = LayoutSettings()..load(SettingsReader(out));
    expect(again.cardSize(CardPage.library), CardSize.small);
    expect(again.cardSize(CardPage.audiobooks), CardSize.auto);
    expect(again.cardSize(CardPage.videos), CardSize.extraLarge);
    // Something unknown (a newer version's size) reads as Automatic.
    expect((LayoutSettings()..load(SettingsReader({'booksCardSize': 'giant'}))).cardSize(CardPage.audiobooks), CardSize.auto);
    expect(layout.scopeExceptions['videosCardSize'], SettingScope.device);
  });

  testWidgets('the page\'s button picks a size, ticked, for that page only', (tester) async {
    final layout = LayoutSettings();
    await tester.pumpWidget(MaterialApp(
      home: ChangeNotifierProvider<LayoutSettings>.value(
        value: layout,
        child: const Scaffold(body: Row(children: [CardSizeButton(page: CardPage.audiobooks)])),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('card-size-audiobooks')));
    await tester.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('card-size-audiobooks-large')));
    await tester.pumpAndSettle();
    expect(layout.cardSize(CardPage.audiobooks), CardSize.large);
    expect(layout.cardSize(CardPage.library), CardSize.auto);
    expect(layout.cardSize(CardPage.videos), CardSize.auto);
    await tester.tap(find.byKey(const ValueKey('card-size-audiobooks')));
    await tester.pumpAndSettle();
    expect(
        find.descendant(of: find.byKey(const ValueKey('card-size-audiobooks-large')), matching: find.byIcon(Icons.check)),
        findsOneWidget);
  });
}

// Draws the real Settings screen at big window sizes (19 Dec 2026, the user: "settings buttons don't take
// up the whole space when window is maximised"), off-screen, to C:\Temp\ht\preview (or OUT).
//   flutter test tool/settings_wide_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/update_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/state/equalizer_model.dart';
import 'package:hometunes/ui/screens/settings/settings_screen.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');

  testWidgets('settings at big window sizes', (tester) async {
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
        await loader.load();
      }
    });
    // ignore: invalid_use_of_visible_for_testing_member
    PackageInfo.setMockInitialValues(
        appName: 'HomeTunes', packageName: 'x', version: '0.2.21', buildNumber: '173', buildSignature: '');
    Directory(out).createSync(recursive: true);
    final dir = Directory(r'C:\Temp\ht\preview-data\settings_wide');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);
    final lib = LibraryModel(Storage.at(dir));
    final nav = AppNav();
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    for (final size in [const Size(1200, 800), const Size(1920, 1080), const Size(2560, 1440), const Size(1400, 3200)]) {
      tester.view.physicalSize = size;
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: nav),
          ChangeNotifierProvider(create: (_) => EqualizerModel(Storage.at(dir))),
          ChangeNotifierProvider(create: (_) => VideoLibraryModel(Storage.at(dir), lib)),
          ChangeNotifierProvider(create: (_) => UpdateModel(Storage.at(dir), readVersion: () async => '0.2.21')),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(defaultPalette, 1.0),
            home: const SettingsScreen(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      for (final page in ['appearance', 'library', 'videos']) {
        nav.openSettings(page);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await b.toImage();
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$out\\settings-wide-$page-${size.width.toInt()}.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
    }
  });
}

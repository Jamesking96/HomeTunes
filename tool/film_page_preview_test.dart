// Draws a film's page (10 Dec 2026, media redesign Part 2) off-screen and saves pictures to
// C:\Temp\ht\preview (nothing is shown on screen): on a computer, a phone and the TV. Uses two
// real pictures from HomeTunes' server picture cache when they're there (PICTURES points at the
// folder; the names are below), else plain ones.
//   flutter test tool/film_page_preview_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/models/video_item.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/nav.dart';
import 'package:hometunes/ui/screens/video_collection_screen.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/tv/tv_collection_page.dart';
import 'package:hometunes/ui/tv/tv_focus.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

void main() {
  const out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\preview');
  const pictures = String.fromEnvironment('PICTURES',
      defaultValue: r'C:\Users\you\AppData\Roaming\com.hometunes\HomeTunes\hometunes\art\server-video\server');
  const wideName = 'wide.jpg';
  const posterName = 'poster.jpg';

  testWidgets('film page previews', (tester) async {
    late Directory dir;
    late LibraryModel lib;
    late VideoLibraryModel videos;
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
        await loader.load();
      }
      // The icons (the tests draw none otherwise).
      final icons = File(r'C:\Users\you\flutter\bin\cache\artifacts\material_fonts\materialicons-regular.otf');
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
      }
      Directory(out).createSync(recursive: true);
      dir = Directory.systemTemp.createTempSync('hometunes_film_preview');
      final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
      final art = Directory(p.join(storage.artDir, 'server-video', 'den'))..createSync(recursive: true);
      String picture(String name, int w, int h) {
        final to = p.join(art.path, name);
        final from = File(p.join(pictures, name));
        if (from.existsSync()) {
          from.copySync(to);
        } else {
          File(to).writeAsBytesSync(img.encodeJpg(img.Image(width: w, height: h)..clear(img.ColorRgb8(60, 70, 90))));
        }
        return to;
      }

      final wide = picture(wideName, 1280, 720), poster = picture(posterName, 600, 900);
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
      VideoItem film(String id, String title, {bool extra = false}) => VideoItem(
            id: 'jf:den:$id',
            path: 'jellyfin://den/$id.mkv',
            title: title,
            collection: 'The Thing',
            category: 'Films',
            year: 1982,
            genre: 'Horror, Mystery, Science Fiction',
            extra: extra,
            duration: extra ? const Duration(minutes: 2, seconds: 31) : const Duration(milliseconds: 6514121),
            thumb: extra ? null : wide,
            cover: poster,
            description: extra
                ? null
                : 'In remote Antarctica, a group of American research scientists are disturbed at their base camp by a '
                    'helicopter shooting at a sled dog. When they take in the dog, it brutally attacks both human beings '
                    'and canines in the camp and they discover that the beast can assume the shape of its victims.',
            subtitles: [
              'jfsub:{"i":3,"f":"srt","t":"English","l":"eng"}',
              'jfsub:{"i":4,"f":"srt","t":"Spanish","l":"spa"}',
            ],
          );
      videos.setServerVideos('den', [film('a', 'The Thing'), film('t', 'Trailer', extra: true)]);
      final c = videos.collectionNamed('The Thing')!;
      videos.groups.create('John Carpenter', [c]);
      videos.savePlace('jf:den:a', const Duration(minutes: 41, seconds: 12), const Duration(milliseconds: 6514121));
    });
    final c = videos.collectionNamed('The Thing')!;
    final key = GlobalKey();

    Future<void> shoot(String name, Size size, Widget home, {bool tv = false}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(const SizedBox()); // a fresh app each time
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: videos),
          ChangeNotifierProvider(create: (_) => AppNav()),
        ],
        child: RepaintBoundary(
          key: key,
          child: tv
              ? MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: tvTheme(buildTheme(), AppColors.accent),
                  builder: (context, child) => TvFocus(enabled: true, sounds: false, child: child!),
                  home: Scaffold(body: home),
                )
              : MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(), home: home),
        ),
      ));
      // Every picture on the page, decoded before the shot.
      await tester.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e).timeout(const Duration(seconds: 5), onTimeout: () {});
        }
      });
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400))); // pictures load
        await tester.pumpAndSettle();
      }
      await tester.runAsync(() async {
        final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final png = await (await b.toImage()).toByteData(format: ui.ImageByteFormat.png);
        File(p.join(out, '$name.png')).writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    // Twice: the first time loads the pictures.
    await shoot('film-page-pc', const Size(1400, 900), VideoCollectionScreen(name: c.key));
    await shoot('film-page-pc', const Size(1400, 900), VideoCollectionScreen(name: c.key));
    await shoot('film-page-tv', const Size(1920, 1080), TvCollectionPage(name: c.key), tv: true);
    await shoot('film-page-phone', const Size(412, 900), VideoCollectionScreen(name: c.key));
    await shoot('film-page-tv', const Size(1920, 1080), TvCollectionPage(name: c.key), tv: true);
    tester.view.reset();
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await videos.settle();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });
  });
}

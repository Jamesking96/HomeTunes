// Draws a show's page (10 Dec 2026, media redesign Part 6) off-screen and saves pictures to
// C:\Temp\ht\preview (nothing is shown on screen): on a computer, a phone and the TV, with plain
// coloured pictures.
//   flutter test tool/show_page_preview_test.dart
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

  testWidgets('show page previews', (tester) async {
    late Directory dir;
    late LibraryModel lib;
    late VideoLibraryModel videos;
    await tester.runAsync(() async {
      for (final f in [r'C:\Windows\Fonts\segoeui.ttf', r'C:\Windows\Fonts\segoeuib.ttf']) {
        final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
        await loader.load();
      }
      final icons = File(p.join(Platform.environment['FLUTTER_ROOT'] ?? '', 'bin', 'cache', 'artifacts', 'material_fonts', 'materialicons-regular.otf'));
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())))).load();
      }
      Directory(out).createSync(recursive: true);
      dir = Directory.systemTemp.createTempSync('hometunes_show_preview');
      final storage = Storage.at(Directory(p.join(dir.path, 'data'))..createSync());
      final art = Directory(p.join(storage.artDir, 'server-video', 'den'))..createSync(recursive: true);
      // Plain coloured pictures: the show's poster, a still, and a poster for two of its seasons.
      String picture(String name, int w, int h, img.Color colour) {
        final to = p.join(art.path, name);
        File(to).writeAsBytesSync(img.encodeJpg(img.Image(width: w, height: h)..clear(colour)));
        return to;
      }

      final poster = picture('show.jpg', 600, 900, img.ColorRgb8(40, 90, 120));
      final still = picture('still.jpg', 1280, 720, img.ColorRgb8(70, 60, 50));
      final s1 = picture('s1.jpg', 600, 900, img.ColorRgb8(150, 80, 40));
      final s2 = picture('s2.jpg', 600, 900, img.ColorRgb8(60, 120, 70));
      lib = LibraryModel(storage);
      videos = VideoLibraryModel(storage, lib);
      VideoItem ep(int s, int e, String title, {String? seasonTitle, String? seasonCover}) => VideoItem(
            id: 'jf:den:$s-$e',
            path: 'jellyfin://den/$s-$e.mkv',
            title: title,
            collection: 'Silo',
            category: 'TV',
            season: s,
            episode: e,
            seasonTitle: seasonTitle,
            year: 2022 + s,
            genre: 'Drama, Science Fiction',
            duration: const Duration(minutes: 50),
            thumb: still,
            cover: poster,
            seasonCover: seasonCover,
            info: VideoInfo(audience: 7.5 + (e % 5) / 5),
            showInfo: const VideoInfo(
              audience: 8.1,
              critics: 88,
              tagline: 'The truth is out there. Not down here.',
              studios: ['AMC Studios'],
              writers: ['Graham Yost'],
              premiered: '2023-05-05',
              imdbId: 'tt14688458',
              tmdbId: '125988',
              cast: [
                CastMember('Rebecca Ferguson', role: 'Juliette Nichols'),
                CastMember('Common', role: 'Robert Sims'),
                CastMember('Tim Robbins', role: 'Bernard Holland'),
                CastMember('Harriet Walter', role: 'Martha Walker'),
              ],
            ),
            description: 'Episode $e of season $s.',
            showPlot: 'In a ruined and toxic future, thousands live in a giant silo deep underground. After its sheriff '
                'breaks a cardinal rule and residents die mysteriously, engineer Juliette starts to uncover shocking secrets.',
            subtitles: ['jfsub:{"i":3,"f":"srt","t":"English","l":"eng"}'],
          );
      videos.setServerVideos('den', [
        for (var e = 1; e <= 10; e++) ep(1, e, 'Episode $e', seasonCover: s1),
        for (var e = 1; e <= 10; e++) ep(2, e, 'Episode $e', seasonTitle: 'Outside', seasonCover: s2),
        ep(0, 1, 'Behind the scenes'),
      ]);
      await videos.setWatched([for (var e = 1; e <= 10; e++) 'jf:den:1-$e', 'jf:den:2-1', 'jf:den:2-2'], true);
      videos.savePlace('jf:den:2-3', const Duration(minutes: 12, seconds: 40), const Duration(minutes: 50));
    });
    final c = videos.collectionNamed('Silo')!;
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

    await shoot('show-page-pc', const Size(1400, 1000), VideoCollectionScreen(name: c.key));
    await shoot('show-page-pc', const Size(1400, 1000), VideoCollectionScreen(name: c.key));
    await shoot('show-page-tv', const Size(1920, 1080), TvCollectionPage(name: c.key), tv: true);
    await shoot('show-page-phone', const Size(412, 1400), VideoCollectionScreen(name: c.key));
    await shoot('show-page-pc-long', const Size(1400, 1800), VideoCollectionScreen(name: c.key));
    await shoot('show-page-tv', const Size(1920, 1080), TvCollectionPage(name: c.key), tv: true);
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

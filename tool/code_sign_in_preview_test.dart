// Draws signing in with a code and Approve a device… off-screen (nothing is shown on screen), on a
// PC, a phone and the TV, to C:\Temp\ht\code-preview (or --dart-define=OUT=<folder>). Invented names.
//   flutter test tool/code_sign_in_preview_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hometunes/services/secret_store.dart';
import 'package:hometunes/services/server_finder.dart';
import 'package:hometunes/services/storage.dart';
import 'package:hometunes/state/device_setup.dart';
import 'package:hometunes/state/library_model.dart';
import 'package:hometunes/state/profiles_model.dart';
import 'package:hometunes/state/server_videos.dart';
import 'package:hometunes/state/servers_model.dart';
import 'package:hometunes/state/video_library_model.dart';
import 'package:hometunes/ui/library_providers.dart';
import 'package:hometunes/ui/screens/settings/server_settings.dart';
import 'package:hometunes/ui/theme.dart';
import 'package:hometunes/ui/tv/tv_focus.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _out = String.fromEnvironment('OUT', defaultValue: r'C:\Temp\ht\code-preview');

/// The sending screen without a network.
class _Shown extends SetupSender {
  _Shown(ServersModel servers, ServerVideosModel jellyfin) : super(servers: servers, jellyfin: jellyfin, deviceName: 'PC');
  @override
  String get peerName => 'TV';
  @override
  String get digits => '482913';
  @override
  void look() {}
  void show(SetupStep s) {
    step = s;
    notifyListeners();
  }
}

void main() {
  setUpAll(() async {
    for (final (family, file) in [('Segoe UI', r'C:\Windows\Fonts\segoeui.ttf'), ('Roboto', r'C:\Windows\Fonts\segoeui.ttf')]) {
      await (FontLoader(family)..addFont(File(file).readAsBytes().then((b) => ByteData.sublistView(b)))).load();
    }
    final icons = File('${Platform.environment['FLUTTER_ROOT'] ?? ''}\\bin\\cache\\artifacts\\material_fonts\\MaterialIcons-Regular.otf');
    if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(icons.readAsBytes().then((b) => ByteData.sublistView(b)))).load();
    Directory(_out).createSync(recursive: true);
  });

  for (final (name, size, ratio, tv) in [('pc', const Size(1100, 860), 1.0, false), ('phone', const Size(412, 860), 2.0, false), ('tv', const Size(960, 540), 2.0, true)]) {
    testWidgets(name, (tester) async {
      tester.view.physicalSize = size * ratio;
      tester.view.devicePixelRatio = ratio;
      addTearDown(tester.view.reset);
      if (tv) addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      final dir = Directory.systemTemp.createTempSync('ht_code_preview');
      final storage = Storage.at(dir);
      final lib = LibraryModel(storage, secrets: MemorySecretStore());
      final servers = ServersModel(storage, lib)
        ..find = () async => const [FoundServer(id: 'a', name: 'Den', url: 'http://192.168.0.10:8096')];
      final videos = VideoLibraryModel(storage, lib);
      http.Response json(Object o) => http.Response(jsonEncode(o), 200);
      final model = ServerVideosModel(
        storage: storage,
        servers: servers,
        videos: videos,
        secrets: lib.secrets,
        httpClient: () => MockClient((r) async => switch (r.url.path) {
              '/QuickConnect/Enabled' => json(true),
              '/QuickConnect/Initiate' => json({'Code': '482913', 'Secret': 'x'}),
              '/QuickConnect/Connect' => json({'Authenticated': false}),
              _ => http.Response('', 404),
            }),
      );
      await tester.runAsync(model.load);
      final key = GlobalKey();
      final base = buildTheme();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ...libraryProviders(lib),
          ChangeNotifierProvider.value(value: servers),
          ChangeNotifierProvider.value(value: model),
          ChangeNotifierProvider.value(value: videos),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: tv ? tvTheme(base, base.colorScheme.primary) : base,
            builder: tv ? (context, child) => TvFocus(enabled: true, child: child!) : null,
            home: const Scaffold(body: ServerSettings()),
          ),
        ),
      ));
      Future<void> settle() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> shoot(String what) => tester.runAsync(() async {
            final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final png = await (await b.toImage(pixelRatio: tv ? 1.5 : 1)).toByteData(format: ui.ImageByteFormat.png);
            File('$_out\\$name-$what.png').writeAsBytesSync(png!.buffer.asUint8List());
          });
      final context = tester.element(find.byType(ServerSettings));
      showServerDialog(context, servers, forKind: MediaKind.videos);
      await settle();
      await tester.tap(find.byKey(const ValueKey('found-a')));
      await settle();
      await shoot('1-add');
      await tester.ensureVisible(find.byKey(const ValueKey('server-code')));
      await tester.tap(find.byKey(const ValueKey('server-code')));
      await settle();
      await shoot('2-code');
      await tester.tap(find.text('Cancel').last);
      await settle();
      await tester.tap(find.text('Cancel').last);
      await settle();
      const s = ServerEntry(id: 'x', type: ServerType.jellyfin, name: 'Den', url: 'http://192.168.0.10:8096', username: 'sam', uses: {MediaKind.videos});
      showApproveDevice(context, model, s);
      await settle();
      await shoot('3-approve');
      await tester.tap(find.text('Cancel').last);
      await settle();
      await tester.scrollUntilVisible(find.byKey(const ValueKey('setup-new-device')), 100, scrollable: find.byType(Scrollable).first);
      await shoot('4-page');
      // Setting up from another device: the digits, and what to send.
      final sender = _Shown(servers, model)
        ..step = SetupStep.comparing
        ..signIns = [
          for (final (id, who, pin) in [('p1', 'Sam', null), ('p2', 'Ana', 'x')])
            for (final (type, what) in [(ServerType.jellyfin, 'Den'), (ServerType.audiobookshelf, 'Shelf')])
              SetupSignIn(
                server: ServerEntry(id: what, type: type, name: what, url: 'http://192.168.0.10', username: who, uses: const {}),
                serverKey: what,
                mine: false,
                person: Profile(id: id, name: who, colour: id == 'p1' ? 0xFF4FC3F7 : 0xFF81C784, icon: 'music', pin: pin),
              ),
        ];
      showDialog<void>(context: context, builder: (_) => SetupSenderDialog(model: sender));
      await settle();
      await shoot('5-digits');
      sender.show(SetupStep.choosing);
      await settle();
      await shoot('6-choose');
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }
}

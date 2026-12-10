// Whether the device is on Wi-Fi (or a cable) right now (0.2.18), for Settings › Servers ›
// Wi-Fi only: phones and TVs don't read the servers over mobile data. Computers count as on
// Wi-Fi. Watched from start-up (main.dart), so the server readers can ask without waiting.
import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class NetworkKind {
  /// True on Wi-Fi or a cable; false on mobile data or nothing; null before the first answer.
  static bool? onWifi;

  static StreamSubscription<List<ConnectivityResult>>? _watching;

  static bool _wifi(List<ConnectivityResult> r) => r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet);

  /// Starts watching (once). Not Android: always on Wi-Fi.
  static Future<void> watch() async {
    if (!Platform.isAndroid) {
      onWifi = true;
      return;
    }
    if (_watching != null) return;
    try {
      onWifi = _wifi(await Connectivity().checkConnectivity());
      _watching = Connectivity().onConnectivityChanged.listen((r) => onWifi = _wifi(r));
    } catch (e) {
      debugPrint('HomeTunes: can\'t tell the network kind: $e');
      onWifi = null;
    }
  }

  /// Wi-Fi only is on and the device is known to be off Wi-Fi.
  static bool blocks({required bool wifiOnly}) => wifiOnly && onWifi == false;
}

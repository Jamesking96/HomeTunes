// Finds the Jellyfin servers on the home network (0.2.35, docs: 28_FASTER_SIGN_IN_PLAN), so a new
// device doesn't need the address typed in. Jellyfin answers the words "Who is JellyfinServer?"
// sent to UDP port 7359 with its address, name and id. Nothing about the user or this device is
// sent, and nothing is connected to until the user picks a server.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A server that answered.
class FoundServer {
  const FoundServer({required this.id, required this.name, required this.url});
  final String id;
  final String name;
  final String url;
}

const _question = 'Who is JellyfinServer?';
const jellyfinFinderPort = 7359;

/// What [data], sent by [from], says about a server; null when it isn't a Jellyfin server's answer.
///
/// The address in it can be one this device can't reach (a PC with a VPN or Docker tells its other
/// one), so a plain http address uses the one the answer came from, with the port it gave.
FoundServer? readFinderAnswer(List<int> data, String from) {
  if (data.length > 4096) return null;
  try {
    final j = jsonDecode(utf8.decode(data));
    if (j is! Map || j['Id'] is! String || j['Address'] is! String) return null;
    final said = Uri.tryParse((j['Address'] as String).trim());
    if (said == null || said.host.isEmpty || (said.scheme != 'http' && said.scheme != 'https')) return null;
    var url = (said.scheme == 'http' ? said.replace(host: from) : said).toString();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    var name = '${j['Name'] ?? ''}'.replaceAll(RegExp(r'[\x00-\x1f\s]+'), ' ').trim();
    if (name.length > 60) name = '${name.substring(0, 60)}…';
    return FoundServer(id: j['Id'] as String, name: name.isEmpty ? 'Jellyfin' : name, url: url);
  } catch (_) {
    return null;
  }
}

/// The Jellyfin servers that answer within [wait], each once. Never throws; empty when none do
/// (or this network doesn't let devices see each other), and the address is typed as before.
Future<List<FoundServer>> findJellyfinServers({Duration wait = const Duration(seconds: 2)}) async {
  // Tests don't look round the real network.
  if (!kReleaseMode && Platform.environment.containsKey('FLUTTER_TEST')) return const [];
  final found = <String, FoundServer>{};
  final sockets = <RawDatagramSocket>[];
  try {
    // From each of this device's own addresses: with a VPN on, the usual way out isn't the home
    // network.
    final cards = await NetworkInterface.list(type: InternetAddressType.IPv4);
    for (final a in [for (final c in cards) ...c.addresses]) {
      try {
        final s = await RawDatagramSocket.bind(a, 0);
        sockets.add(s);
        s.broadcastEnabled = true;
        s.listen((event) {
          if (event != RawSocketEvent.read) return;
          final d = s.receive();
          final server = d == null ? null : readFinderAnswer(d.data, d.address.address);
          if (server != null) found.putIfAbsent(server.id, () => server);
        }, onError: (_) {});
        final near = a.rawAddress;
        for (final to in ['255.255.255.255', '${near[0]}.${near[1]}.${near[2]}.255']) {
          try {
            s.send(utf8.encode(_question), InternetAddress(to), jellyfinFinderPort);
          } catch (_) {}
        }
      } catch (_) {}
    }
    if (sockets.isNotEmpty) await Future<void>.delayed(wait);
  } catch (_) {
  } finally {
    for (final s in sockets) {
      s.close();
    }
  }
  return found.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

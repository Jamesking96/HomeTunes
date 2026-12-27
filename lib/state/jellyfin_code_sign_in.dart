// Signing in to a Jellyfin server with a code instead of a password (Jellyfin's Quick Connect;
// 0.2.35, docs: 28_FASTER_SIGN_IN_PLAN). The user, 27 Dec 2026: "loging in on so many devices is
// becoming a pain". This device shows six digits; they're typed in on a device that's already
// signed in (HomeTunes' Approve a device…, or Jellyfin's website), and the server then gives this
// one its own sign-in. The password is never typed, sent or saved here.
//
// The digits only name the request. What fetches the sign-in is a secret the server gave this
// device with them: it's kept in memory, and never shown, saved or logged.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/jellyfin_client.dart';
import '../services/subsonic_client.dart' show isPlainHttpToInternet;

enum CodeStep {
  /// Asking the server for a code.
  asking,

  /// Showing [JellyfinCodeSignIn.code], waiting for it to be approved.
  waiting,

  /// [JellyfinCodeSignIn.result] is there.
  done,

  /// [JellyfinCodeSignIn.problem] says what went wrong.
  problem,
}

/// A sign-in given for a code: whose, and the address that worked.
class JellyfinCodeResult {
  const JellyfinCodeResult({required this.signIn, required this.username, required this.base});
  final JellyfinSignIn signIn;
  final String username;
  final String base;
}

class JellyfinCodeSignIn extends ChangeNotifier {
  JellyfinCodeSignIn({required this.urls, required this.makeClient, this.every = const Duration(seconds: 3)});

  /// The addresses to try, in order (candidateUrls).
  final List<String> urls;
  final JellyfinClient Function(String base) makeClient;

  /// How often the server is asked whether the code was approved.
  final Duration every;

  /// The server forgets a code by itself after about ten minutes; this stops asking when it's away.
  static const giveUpAfter = Duration(minutes: 12);

  CodeStep step = CodeStep.asking;
  String? code;
  String? problem;
  JellyfinCodeResult? result;

  JellyfinClient? _client;
  String? _secret;
  Timer? _timer;
  int _asked = 0;
  bool _disposed = false;

  /// Each [start] is a new try: answers to an older one are ignored.
  int _try = 0;

  /// Asks for a code (or a new one).
  Future<void> start() async {
    final mine = ++_try;
    _drop();
    step = CodeStep.asking;
    code = problem = null;
    notifyListeners();
    String? why;
    for (final base in urls) {
      // The sign-in would come back the same way: never plain http over the internet.
      if (isPlainHttpToInternet(base)) {
        why ??= 'HomeTunes won\'t sign in over plain http to an address on the internet. '
            'Use https, or connect over your home network or Tailscale.';
        continue;
      }
      final c = makeClient(base);
      try {
        if (!await c.quickConnectEnabled()) {
          throw const JellyfinException(
              'Quick Connect is switched off on this server. Switch it on in Jellyfin\'s dashboard (General), or use your password.',
              fromServer: true);
        }
        final q = await c.startQuickConnect();
        if (_over(mine)) return c.close();
        _client = c;
        _secret = q.secret;
        code = q.code;
        step = CodeStep.waiting;
        _asked = 0;
        _wait(mine);
        notifyListeners();
        return;
      } on JellyfinException catch (e) {
        c.close();
        if (_over(mine)) return;
        why = e.message;
        if (e.fromServer) break; // a real answer: no point trying http as well
      }
    }
    _fail(why ?? 'Type the server\'s address first.');
  }

  bool _over(int mine) => _disposed || mine != _try;

  void _wait(int mine) => _timer = Timer(every, () => unawaited(_check(mine)));

  Future<void> _check(int mine) async {
    final c = _client, secret = _secret;
    if (_over(mine) || c == null || secret == null) return;
    try {
      if (!await c.quickConnectApproved(secret)) {
        if (_over(mine)) return;
        if (every * ++_asked > giveUpAfter) return _fail(_ranOut);
        return _wait(mine);
      }
      if (_over(mine)) return;
      final r = await c.finishQuickConnect(secret);
      if (_over(mine)) {
        // Cancelled as it came: the sign-in isn't left behind on the server.
        final late = makeClient(c.baseUrl)..token = r.signIn.token;
        await late.signOut();
        return late.close();
      }
      result = JellyfinCodeResult(signIn: r.signIn, username: r.username, base: c.baseUrl);
      step = CodeStep.done;
      _drop();
      notifyListeners();
    } on JellyfinException catch (e) {
      if (_over(mine)) return;
      // The server is away for a moment: keep asking. Anything it does say ends the try.
      if (!e.fromServer) {
        if (every * ++_asked > giveUpAfter) return _fail(e.message);
        return _wait(mine);
      }
      _fail(e.status == 404 ? _ranOut : e.message);
    }
  }

  static const _ranOut = 'The code ran out before it was approved.';

  void _fail(String why) {
    if (_disposed) return;
    _drop();
    code = null;
    problem = why;
    step = CodeStep.problem;
    notifyListeners();
  }

  void _drop() {
    _timer?.cancel();
    _timer = null;
    _client?.close();
    _client = null;
    _secret = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _drop();
    super.dispose();
  }
}

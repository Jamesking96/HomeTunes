part of '../server_settings.dart';

// Settings › Servers: signing in to a Jellyfin server with a code, and approving another device's
// code from one that's signed in (0.2.35, docs: 28_FASTER_SIGN_IN_PLAN; Jellyfin's Quick Connect).

/// Shows a code for the server at [url] and waits for it to be approved. Null when cancelled.
Future<JellyfinCodeResult?> showCodeSignIn(BuildContext context, ServerVideosModel model, String url) =>
    showDialog<JellyfinCodeResult>(
      context: context,
      // A tap beside it would throw the code away while it's being typed in elsewhere.
      barrierDismissible: false,
      builder: (_) => _CodeSignInDialog(signIn: model.codeSignIn(url)),
    );

/// Signs in to [server] (already in the list) with a code, as whoever approves it.
Future<void> signInWithCode(BuildContext context, ServersModel servers, ServerVideosModel model, ServerEntry server) async {
  final r = await showCodeSignIn(context, model, server.url);
  if (r == null) return;
  model.holdCode(server.url, r);
  // Any password saved for it is dropped: it isn't needed, and may be the one turned down.
  await servers.update(server.copyWith(username: r.username), password: '');
  await model.finishCode(servers.byId(server.id) ?? server);
}

/// "482 913": easier to read across a room.
String spacedCode(String code) => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

class _CodeSignInDialog extends StatefulWidget {
  const _CodeSignInDialog({required this.signIn});
  final JellyfinCodeSignIn signIn;

  @override
  State<_CodeSignInDialog> createState() => _CodeSignInDialogState();
}

class _CodeSignInDialogState extends State<_CodeSignInDialog> {
  JellyfinCodeSignIn get _signIn => widget.signIn;

  @override
  void initState() {
    super.initState();
    _signIn.addListener(_changed);
    unawaited(_signIn.start());
  }

  void _changed() {
    if (!mounted) return;
    if (_signIn.step == CodeStep.done) {
      Navigator.pop(context, _signIn.result);
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _signIn.removeListener(_changed);
    _signIn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = _signIn.code;
    return AlertDialog(
      title: const Text('Sign in with a code'),
      content: SizedBox(
        width: settingsDialogWidth(context, 460),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_signIn.step == CodeStep.problem)
              _StatusLine(_signIn.problem ?? '', ok: false)
            else if (code == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else ...[
              const Text('On a device that\'s already signed in, type this code:'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: FittedBox(
                    child: Text(
                      spacedCode(code),
                      key: const ValueKey('sign-in-code'),
                      semanticsLabel: code.split('').join(' '),
                      style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w700, letterSpacing: 4),
                    ),
                  ),
                ),
              ),
              const Text('• In HomeTunes: Settings › Servers, the Jellyfin server\'s three-dot menu, Approve a device…'),
              const SizedBox(height: 4),
              const Text('• Or on Jellyfin\'s website: your user picture, then Quick Connect'),
              const SizedBox(height: 12),
              Text('This device signs in by itself once the code is approved.',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13)),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(autofocus: code != null, onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        if (_signIn.step == CodeStep.problem)
          FilledButton(
            key: const ValueKey('new-code'),
            autofocus: true,
            onPressed: () => unawaited(_signIn.start()),
            child: const Text('Get a new code'),
          ),
      ],
    );
  }
}

/// Approve a device…: types another device's code, which signs it in to [server] as this user.
Future<void> showApproveDevice(BuildContext context, ServerVideosModel model, ServerEntry server) =>
    showDialog<void>(context: context, builder: (_) => _ApproveDeviceDialog(model: model, server: server));

class _ApproveDeviceDialog extends StatefulWidget {
  const _ApproveDeviceDialog({required this.model, required this.server});
  final ServerVideosModel model;
  final ServerEntry server;

  @override
  State<_ApproveDeviceDialog> createState() => _ApproveDeviceDialogState();
}

class _ApproveDeviceDialogState extends State<_ApproveDeviceDialog> {
  final _code = TextEditingController();
  bool _working = false, _done = false;
  String? _problem;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _approve() async {
    if (_working || _done) return;
    setState(() {
      _working = true;
      _problem = null;
    });
    final why = await widget.model.approveCode(widget.server, _code.text);
    if (!mounted) return;
    setState(() {
      _working = false;
      _problem = why;
      _done = why == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.server;
    return AlertDialog(
      title: const Text('Approve a device'),
      content: SizedBox(
        width: settingsDialogWidth(context, 420),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_done)
              const _StatusLine('Approved. The other device signs in within a few seconds.', ok: true)
            else ...[
              Text('Type the code the other device shows. It will be signed in to ${s.name} as ${s.username}.'),
              const SizedBox(height: 12),
              TvTextField(field: TextField(
                key: const ValueKey('approve-code'),
                controller: _code,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Code', hintText: '6 digits'),
                onSubmitted: (_) => _approve(),
              )),
              const SizedBox(height: 12),
              Text('Only approve a code you can see on your own device. Whoever\'s device it is can use your account.',
                  style: TextStyle(color: AppColors.textDim, fontSize: 13)),
              if (_problem != null) ...[const SizedBox(height: 12), _StatusLine(_problem!, ok: false)],
            ],
          ]),
        ),
      ),
      actions: _done
          ? [FilledButton(autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Done'))]
          : [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(
                key: const ValueKey('approve-device'),
                onPressed: _working ? null : _approve,
                child: _working
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Approve'),
              ),
            ],
    );
  }
}

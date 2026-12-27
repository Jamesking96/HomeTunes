part of '../server_settings.dart';

// Settings › Servers: setting a new device up from one that's already signed in (0.2.36, docs:
// 28_FASTER_SIGN_IN_PLAN, step 2). "Set up from another device" is the new one, waiting; "Set up a
// new device" is the signed-in one, which finds it, checks the digits and ticks what to send.
// What happens is in state/device_setup.dart.

/// What this device is called on the other one's screen.
String _setupName(BuildContext context) {
  final name = Provider.of<ServerVideosModel?>(context, listen: false)?.deviceName ?? '';
  if (name.isNotEmpty && name != 'Android') return name;
  return tvModeOf(context) ? 'TV' : (Platform.isAndroid ? 'Phone or tablet' : 'HomeTunes device');
}

/// The new device: waits for one that's signed in.
Future<void> showSetUpFromAnother(BuildContext context, ServersModel servers) async {
  final profiles = profilesOf(context, listen: false);
  final model = SetupReceiver(
    servers: servers,
    jellyfin: Provider.of<ServerVideosModel?>(context, listen: false),
    books: Provider.of<ServerBooksModel?>(context, listen: false),
    profiles: profiles,
    storage: servers.storage,
    deviceName: _setupName(context),
  );
  await showDialog<void>(context: context, barrierDismissible: false, builder: (_) => SetupReceiverDialog(model: model));
  // Last, as every screen starts afresh when profiles are switched on.
  await model.finish();
}

/// The signed-in device: finds the new one and sends what's ticked.
Future<void> showSetUpNewDevice(BuildContext context, ServersModel servers) => showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SetupSenderDialog(
        model: SetupSender(
          servers: servers,
          jellyfin: Provider.of<ServerVideosModel?>(context, listen: false),
          profiles: profilesOf(context, listen: false),
          deviceName: _setupName(context),
        ),
      ),
    );

/// The digits both screens show.
class _Digits extends StatelessWidget {
  const _Digits(this.digits);
  final String digits;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: FittedBox(
            child: Text(
              spacedCode(digits),
              key: const ValueKey('setup-digits'),
              semanticsLabel: digits.split('').join(' '),
              style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w700, letterSpacing: 4),
            ),
          ),
        ),
      );
}

class _SetupResults extends StatelessWidget {
  const _SetupResults(this.results);
  final List<SetupResult> results;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final r in results)
          Padding(padding: const EdgeInsets.only(top: 6), child: _StatusLine('${r.what}: ${r.text}', ok: r.ok)),
      ]);
}

class _Busy extends StatelessWidget {
  const _Busy(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
        ]),
      );
}

class _SetupFrame extends StatelessWidget {
  const _SetupFrame({required this.title, required this.children, required this.actions});
  final String title;
  final List<Widget> children, actions;

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: settingsDialogWidth(context, 480),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: children),
          ),
        ),
        actions: actions,
      );
}

// ---- the new device ----

class SetupReceiverDialog extends StatefulWidget {
  const SetupReceiverDialog({super.key, required this.model});
  final SetupReceiver model;

  @override
  State<SetupReceiverDialog> createState() => _SetupReceiverDialogState();
}

class _SetupReceiverDialogState extends State<SetupReceiverDialog> {
  SetupReceiver get m => widget.model;

  @override
  void initState() {
    super.initState();
    unawaited(m.start());
  }

  @override
  void dispose() {
    m.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: m,
        builder: (context, _) {
          final dim = TextStyle(color: AppColors.textDim, fontSize: 13);
          Widget cancel([String text = 'Cancel']) =>
              TextButton(key: ValueKey('setup-cancel-${m.step.name}'), autofocus: true, onPressed: () => Navigator.pop(context), child: Text(text));
          return _SetupFrame(
            title: 'Set up from another device',
            actions: [
              if (m.step == SetupStep.problem) ...[
                cancel('Close'),
                if (m.results.isEmpty) FilledButton(onPressed: () => unawaited(m.start()), child: const Text('Try again')),
              ] else if (m.step == SetupStep.done)
                FilledButton(key: const ValueKey('setup-done'), autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Done'))
              else ...[
                cancel(m.step == SetupStep.comparing && !m.confirmed ? 'They\'re different' : 'Cancel'),
                if (m.step == SetupStep.comparing && !m.confirmed)
                  FilledButton(key: const ValueKey('setup-here-match'), onPressed: m.digitsMatch, child: const Text('They match')),
              ],
            ],
            children: switch (m.step) {
              SetupStep.waiting => [
                  const Text('On a device that\'s already signed in, open Settings › Servers and choose Set up a new device.'),
                  const SizedBox(height: 8),
                  Text('This one shows there as "${m.deviceName}".'),
                  const _Busy('Waiting for the other device…'),
                  Text('Both need to be on the same home network.', style: dim),
                ],
              SetupStep.comparing || SetupStep.choosing => [
                  Text('Does ${m.peerName} show the same digits?'),
                  _Digits(m.digits ?? ''),
                  if (m.confirmed)
                    _Busy('Now carry on on ${m.peerName}: choose what to send.')
                  else
                    Text('Choose They match on both devices.', style: dim),
                ],
              SetupStep.working => [const _Busy('Setting up. This takes a moment…'), _SetupResults(m.results)],
              SetupStep.done => [
                  Text(m.results.any((r) => r.ok)
                      ? 'All done. Your libraries are being read now, which can take a few minutes.'
                      : 'Nothing could be set up.'),
                  _SetupResults(m.results),
                  if (m.tookAbs) ...[const SizedBox(height: 12), Text(absSetupWarning, style: dim)],
                  if (m.turnsProfilesOn) ...[
                    const SizedBox(height: 12),
                    Text('Profiles are switched on here when you choose Done, and HomeTunes goes back to Home.', style: dim),
                  ],
                ],
              SetupStep.problem => [_StatusLine(m.problem ?? '', ok: false), _SetupResults(m.results)],
            },
          );
        },
      );
}

// ---- the signed-in device ----

class SetupSenderDialog extends StatefulWidget {
  const SetupSenderDialog({super.key, required this.model});
  final SetupSender model;

  @override
  State<SetupSenderDialog> createState() => _SetupSenderDialogState();
}

class _SetupSenderDialogState extends State<SetupSenderDialog> {
  SetupSender get m => widget.model;

  /// What's ticked: servers by key, people by id. Null until the lists are known.
  Set<String>? _servers, _people;

  /// People whose PIN has been given.
  final _unlocked = <String>{};

  @override
  void initState() {
    super.initState();
    m.look();
  }

  @override
  void dispose() {
    m.dispose();
    super.dispose();
  }

  /// The people with a sign-in to send, in order.
  List<Profile> get _everyone {
    final seen = <String>{};
    return [
      for (final s in m.signIns)
        if (s.person case final p? when seen.add(p.id)) p,
    ];
  }

  List<SetupSignIn> get _chosen => [
        for (final s in m.signIns)
          if (s.cannot == null && (_servers?.contains(s.serverKey) ?? false) && (s.person == null || (_people?.contains(s.person!.id) ?? false))) s,
      ];

  /// Everything's ticked to begin with, except people whose profile asks for a PIN.
  void _startTicks() {
    if (_servers != null) return;
    final now = m.profiles?.currentId;
    _servers = {for (final s in m.signIns) if (s.cannot == null) s.serverKey};
    _people = {for (final p in _everyone) if (!p.hasPin || p.id == now) p.id};
  }

  Future<void> _tickPerson(Profile p, bool on) async {
    if (on && p.hasPin && p.id != m.profiles?.currentId && !_unlocked.contains(p.id)) {
      if (!await askProfilePin(context, p) || !mounted) return;
      _unlocked.add(p.id);
    }
    setState(() => on ? _people!.add(p.id) : _people!.remove(p.id));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: m,
        builder: (context, _) {
          final dim = TextStyle(color: AppColors.textDim, fontSize: 13);
          if (m.step == SetupStep.choosing) _startTicks();
          final chosen = m.step == SetupStep.choosing ? _chosen : const <SetupSignIn>[];
          return _SetupFrame(
            title: 'Set up a new device',
            actions: [
              if (m.step == SetupStep.done)
                FilledButton(key: const ValueKey('setup-done'), autofocus: true, onPressed: () => Navigator.pop(context), child: const Text('Done'))
              else ...[
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(m.step == SetupStep.comparing ? 'They\'re different' : (m.step == SetupStep.problem ? 'Close' : 'Cancel')),
                ),
                if (m.step == SetupStep.comparing)
                  FilledButton(key: const ValueKey('setup-match'), onPressed: () => unawaited(m.digitsMatch()), child: const Text('They match')),
                if (m.step == SetupStep.choosing)
                  FilledButton(
                    key: const ValueKey('setup-send'),
                    onPressed: chosen.isEmpty ? null : () => unawaited(m.send(chosen)),
                    child: const Text('Send'),
                  ),
                if (m.step == SetupStep.problem && m.results.isEmpty)
                  FilledButton(onPressed: m.look, child: const Text('Try again')),
              ],
            ],
            children: switch (m.step) {
              SetupStep.waiting => [
                  const Text('On the new device, open HomeTunes, go to Settings › Servers and choose Set up from another device. Then choose it here:'),
                  const SizedBox(height: 8),
                  for (final d in m.found)
                    ListTile(
                      key: ValueKey('setup-found-${d.name}'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.devices_other),
                      title: Text(d.name),
                      subtitle: Text(d.address.address),
                      enabled: !m.connecting,
                      onTap: () => unawaited(m.connect(d)),
                    ),
                  _Busy(m.connecting ? 'Connecting…' : 'Looking on your home network…'),
                ],
              SetupStep.comparing => [
                  Text('Does ${m.peerName} show the same digits?'),
                  _Digits(m.digits ?? ''),
                  Text('They prove nothing is listening in between. Your sign-ins are only sent after you say they match.', style: dim),
                ],
              SetupStep.choosing => [
                  if (m.signIns.isEmpty)
                    const Text('This device isn\'t signed in to any servers, so there\'s nothing to send.')
                  else ...[
                    const Text('Servers', style: TextStyle(fontWeight: FontWeight.w600)),
                    ..._serverTicks(),
                    if (_everyone.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Text('Profiles', style: TextStyle(fontWeight: FontWeight.w600)),
                      for (final p in _everyone)
                        CheckboxListTile(
                          key: ValueKey('setup-person-${p.id}'),
                          contentPadding: EdgeInsets.zero,
                          value: _people!.contains(p.id),
                          onChanged: (on) => unawaited(_tickPerson(p, on ?? false)),
                          secondary: ProfileAvatar(p, size: 32),
                          title: Text(p.name),
                          subtitle: p.hasPin && !_unlocked.contains(p.id) && p.id != m.profiles?.currentId ? const Text('Asks for their PIN') : null,
                        ),
                      Text('Profiles the new device doesn\'t have are made there, with their name, colour, icon and PIN. '
                          'Playlists and edits aren\'t sent.', style: dim),
                    ],
                    if (chosen.any((s) => s.server.type == ServerType.audiobookshelf)) ...[
                      const SizedBox(height: 12),
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.info_outline, size: 18, color: Colors.amber),
                        const SizedBox(width: 8),
                        Expanded(child: Text(absSetupWarning, key: const ValueKey('setup-abs-warning'), style: dim)),
                      ]),
                    ],
                  ],
                ],
              SetupStep.working => [_Busy('Setting up ${m.peerName}…'), _SetupResults(m.results)],
              SetupStep.done => [Text('${m.peerName} is set up:'), _SetupResults(m.results)],
              SetupStep.problem => [_StatusLine(m.problem ?? '', ok: false), _SetupResults(m.results)],
            },
          );
        },
      );

  List<Widget> _serverTicks() {
    final seen = <String>{};
    return [
      for (final s in m.signIns)
        if (seen.add(s.serverKey))
          CheckboxListTile(
            key: ValueKey('setup-server-${s.serverKey}'),
            contentPadding: EdgeInsets.zero,
            value: _servers!.contains(s.serverKey),
            // (One person may have a password here for a server and another not.)
            onChanged: m.signIns.every((x) => x.serverKey != s.serverKey || x.cannot != null)
                ? null
                : (on) => setState(() => on ?? false ? _servers!.add(s.serverKey) : _servers!.remove(s.serverKey)),
            secondary: Icon(serverIcon(s.server.type)),
            title: Text(s.server.name),
            subtitle: Text(s.cannot ?? '${s.server.type.label}${s.mine && s.person != null ? ' · just for ${s.person!.name}' : ''}'),
          ),
    ];
  }
}

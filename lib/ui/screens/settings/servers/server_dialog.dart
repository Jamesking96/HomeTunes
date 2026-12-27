// Settings › Servers: adding or editing a server (type, address, user name, password, what it's
// used for, Test), and the question before plain http to the internet. Part of
// server_settings.dart (refactor phase 6, 9 Oct 2026: moved here unchanged).
part of '../server_settings.dart';

/// Asks before connecting over plain http to a server on the internet (0.1.21, security review
/// #4). True when the user agrees.
Future<bool> askPlainHttp(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect without encryption?'),
        content: const Text(
          'This server didn\'t answer over a secure (https) connection. '
          'HomeTunes can connect over plain http instead, but then your sign-in and what you play '
          'could be read by others on the way.\n\n'
          'Only do this if you trust the network between you and the server. '
          'HomeTunes will remember your answer for this server.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Connect with http')),
        ],
      ),
    ) ==
    true;

/// Adds a server ([forKind] ticks that kind to start with), or edits [editing].
Future<void> showServerDialog(BuildContext context, ServersModel servers, {ServerEntry? editing, MediaKind? forKind}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _ServerDialog(servers: servers, editing: editing, forKind: forKind),
    );

/// The Add a server / Edit server dialog.
class _ServerDialog extends StatefulWidget {
  final ServersModel servers;
  final ServerEntry? editing;
  final MediaKind? forKind;
  const _ServerDialog({required this.servers, this.editing, this.forKind});

  @override
  State<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends State<_ServerDialog> {
  late ServerType _type;
  late final TextEditingController _name, _url, _user, _pass;
  late Set<MediaKind> _uses;
  bool _showPass = false;
  bool _working = false;

  /// With profiles on, a new server can be just for the person adding it (phase 3).
  bool _justForMe = false;
  String? _message;
  bool _messageOk = false;

  /// The Jellyfin servers that answered on the home network (0.2.35).
  List<FoundServer> _found = const [];

  ServerEntry? get _editing => widget.editing;

  /// Profiles are on and this is one of the device's servers (not the main music server, whose
  /// sign-in stays shared, nor one of the person's own): the user name is this person's.
  bool get _signsInPerProfile =>
      widget.servers.split && !_isMain && !(_editing != null && widget.servers.isMine(_editing!)) && !_justForMe;
  LibraryModel get _lib => widget.servers.library;

  /// Saving makes (or changes) the main music server: a Subsonic server when there isn't one yet,
  /// or the main one being edited.
  bool get _isMain =>
      (_editing?.isMain ?? false) || (_editing == null && _type == ServerType.subsonic && widget.servers.main == null);

  @override
  void initState() {
    super.initState();
    final e = _editing;
    // A new server: the first kind that can hold the section's media (Subsonic for music and
    // audiobooks, Jellyfin for videos).
    _type =
        e?.type ??
        (widget.forKind == null
            ? ServerType.subsonic
            : ServerType.values.firstWhere((t) => t.can.contains(widget.forKind)));
    _name = TextEditingController(text: e?.name ?? '');
    _url = TextEditingController(text: e?.url ?? '');
    _user = TextEditingController(text: e?.username ?? '');
    _pass = TextEditingController(text: e != null && e.isMain ? _lib.server.password : '');
    _uses = e == null
        ? _defaultUses(_type)
        : (e.isMain ? {MediaKind.music, if (_lib.serverBooks) MediaKind.audiobooks} : {...e.uses});
    if (e == null) {
      final have = {for (final s in widget.servers.all) s.url.trim().toLowerCase()};
      widget.servers.find().then((f) {
        if (mounted) setState(() => _found = [for (final s in f) if (!have.contains(s.url.toLowerCase())) s]);
      });
    }
    if (e != null && !e.isMain) {
      // The saved password, so it can be shown and kept.
      widget.servers.passwordOf(e).then((p) {
        if (mounted && _pass.text.isEmpty) setState(() => _pass.text = p);
      });
    }
  }

  Set<MediaKind> _defaultUses(ServerType t) =>
      widget.forKind != null && t.can.contains(widget.forKind) ? {widget.forKind!} : {...t.can};

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  void _say(String text, {required bool ok}) => setState(() {
    _message = text;
    _messageOk = ok;
  });

  Future<void> _test() async {
    setState(() {
      _working = true;
      _message = null;
    });
    // Nothing changed on a server signed in to without a password: the sign-in it has is tried.
    final e = _editing;
    final same = e != null && !e.isMain && _pass.text.isEmpty && _type == e.type && _url.text.trim() == e.url && _user.text.trim() == e.username;
    final r = same
        ? await widget.servers.check(e)
        : await widget.servers.probe(_type, _url.text, username: _user.text.trim(), password: _pass.text);
    if (!mounted) return;
    setState(() => _working = false);
    _say(r.message, ok: r.ok);
  }

  /// Signs in with a code instead of a user name and password, then saves the server (0.2.35).
  Future<void> _useCode(ServerVideosModel model) async {
    if (_url.text.trim().isEmpty) return _say('Type or choose the server\'s address first.', ok: false);
    if (_uses.isEmpty) return _say('Tick at least one thing to use it for.', ok: false);
    setState(() => _message = null);
    final r = await showCodeSignIn(context, model, _url.text);
    if (r == null || !mounted) return;
    model.holdCode(_url.text, r);
    _user.text = r.username;
    _pass.text = '';
    final before = {for (final s in widget.servers.all) s.id};
    await _save();
    final saved = widget.servers.all.where((s) => _editing == null ? !before.contains(s.id) : s.id == _editing!.id).firstOrNull;
    if (saved != null) await model.finishCode(saved);
  }

  Future<void> _save() async {
    if (_url.text.trim().isEmpty) return _say('Type the server\'s address.', ok: false);
    if (_uses.isEmpty) return _say('Tick at least one thing to use it for.', ok: false);
    setState(() {
      _working = true;
      _message = null;
    });
    final servers = widget.servers;
    String? err;
    if (_isMain) {
      if (_user.text.trim().isEmpty) {
        setState(() => _working = false);
        return _say('Type the user name to sign in with.', ok: false);
      }
      final s = _lib.server;
      final changed = s.url != _url.text.trim() || s.username != _user.text.trim() || s.password != _pass.text;
      if (changed || !s.isComplete) {
        // The password isn't trimmed: spaces could be part of it.
        final config = ServerConfig(url: _url.text.trim(), username: _user.text.trim(), password: _pass.text);
        err = await _lib.connectServer(config);
        if (err == LibraryModel.httpConsentNeeded && mounted) {
          err = await askPlainHttp(context)
              ? await _lib.connectServer(config, allowPlainHttp: true)
              : 'Not connected. Set up https on the server, or connect over your home network or Tailscale.';
        }
      }
      if (err == null) {
        await servers.renameMain(_name.text);
        // Music is always on for the main server (its "Music" chip is fixed); audiobooks follow
        // the chip ("Audiobooks from the music server").
        final main = servers.main;
        if (main != null) await servers.setUse(main, MediaKind.audiobooks, _uses.contains(MediaKind.audiobooks));
      }
    } else if (_editing == null) {
      await servers.add(
        type: _type,
        name: _name.text,
        url: _url.text,
        username: _user.text,
        password: _pass.text,
        uses: _uses,
        justForMe: _justForMe,
      );
    } else {
      await servers.update(
        _editing!.copyWith(
          type: _type,
          name: _name.text.trim().isEmpty ? ServerEntry.nameFor(_url.text) : _name.text.trim(),
          url: _url.text.trim(),
          username: _user.text.trim(),
          uses: _uses,
        ),
        password: _pass.text,
      );
      if (!mounted) return;
      if (_pass.text.isNotEmpty) Provider.of<ServerVideosModel?>(context, listen: false)?.passwordChanged(widget.servers.byId(_editing!.id)!);
    }
    if (!mounted) return;
    setState(() => _working = false);
    if (err != null) return _say(err, ok: false);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final editingMain = _editing?.isMain ?? false;
    final willStream = _type.streams && (_isMain);
    final byCode = _type == ServerType.jellyfin ? Provider.of<ServerVideosModel?>(context, listen: false) : null;
    return AlertDialog(
      title: Text(_editing == null ? 'Add a server' : 'Edit ${_editing!.name}'),
      content: SizedBox(
        width: settingsDialogWidth(context, 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<ServerType>(
                key: const ValueKey('server-type'),
                initialValue: _type,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Kind of server'),
                items: [
                  for (final t in ServerType.values)
                    DropdownMenuItem(
                      value: t,
                      child: Row(
                        children: [
                          Icon(serverIcon(t), size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(t.label)),
                          if (t.playsNow.isEmpty)
                            Text('coming later', style: TextStyle(fontSize: 12, color: AppColors.textDim))
                          else if (!t.streams)
                            Text(
                              '${[for (final k in t.playsNow) k.lower].join(', ')} now',
                              style: TextStyle(fontSize: 12, color: AppColors.textDim),
                            ),
                        ],
                      ),
                    ),
                ],
                // The main server stays a Subsonic one.
                onChanged: editingMain
                    ? null
                    : (t) => setState(() {
                        _type = t!;
                        _uses = _defaultUses(t);
                        _message = null;
                      }),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _type.streams
                      ? (_isMain || editingMain
                            ? '${_type.about} It becomes your main music server: its music (and audiobooks) show in HomeTunes.'
                            : '${_type.about} You already have a main music server; this one is saved, and you can '
                                  'switch to it any time with "Make this the main music server".')
                      : _type.playsNow.isNotEmpty
                      ? '${_type.about} HomeTunes plays its ${_type.playsWords} '
                            'now: they show in the ${joinWords([for (final k in _type.playsNow) switch (k) { MediaKind.audiobooks => 'Books', MediaKind.comics => 'Digital Books', _ => k.label }])} tab${_type.playsNow.length == 1 ? '' : 's'}.'
                            '${_type.playsNow.length < _type.can.length ? ' The rest is coming in a later update.' : ''}'
                      : '${_type.about} HomeTunes can\'t play from it yet. Set it up now and it\'s used once that\'s added.',
                  style: TextStyle(fontSize: 12, color: AppColors.textDim),
                ),
              ),
              if (_type == ServerType.jellyfin && _found.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Found on your network', style: TextStyle(fontWeight: FontWeight.w600)),
                for (final f in _found)
                  ListTile(
                    key: ValueKey('found-${f.id}'),
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_url.text == f.url ? Icons.check_circle_outline : Icons.dns_outlined),
                    title: Text(f.name),
                    subtitle: Text(f.url),
                    onTap: () => setState(() {
                      _url.text = f.url;
                      if (_name.text.trim().isEmpty) _name.text = f.name;
                    }),
                  ),
              ],
              const SizedBox(height: 8),
              TvTextField(field: TextField(
                key: const ValueKey('server-name'),
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name (optional)', hintText: 'e.g. Living room PC'),
              )),
              const SizedBox(height: 8),
              TvTextField(field: TextField(
                key: const ValueKey('server-url'),
                controller: _url,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(labelText: 'Server address', hintText: 'e.g. ${_type.example}'),
                onChanged: (_) => setState(() {}),
              )),
              // (0.1.17) Plain http outside the home network: the sign-in could be read on the way.
              if (isPlainHttpToInternet(_url.text)) _HttpWarning(tryHttps: !_url.text.trim().startsWith('http://')),
              if (byCode != null) ...[
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  key: const ValueKey('server-code'),
                  icon: const Icon(Icons.pin_outlined),
                  label: const Text('Sign in with a code'),
                  onPressed: _working ? null : () => unawaited(_useCode(byCode)),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'No password to type: approve the code on a device that\'s already signed in. Or use your user name and password:',
                    style: TextStyle(fontSize: 12, color: AppColors.textDim),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              TvTextField(field: TextField(
                key: const ValueKey('server-user'),
                controller: _user,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Username',
                  // Profiles (phase 3): everyone signs in to the device's servers with their own.
                  helperText: _signsInPerProfile
                      ? 'Your own sign-in: everyone on this device signs in with their own user name. '
                          'Until they do, nothing from this server shows for them.'
                      : null,
                  helperMaxLines: 3,
                ),
              )),
              const SizedBox(height: 8),
              TvTextField(field: TextField(
                key: const ValueKey('server-password'),
                controller: _pass,
                obscureText: !_showPass,
                decoration: InputDecoration(
                  labelText: 'Password',
                  helperText: 'Kept in your system\'s protected storage, never in HomeTunes\' files or backups.',
                  helperMaxLines: 2,
                  suffixIcon: IconButton(
                    icon: Icon(_showPass ? Icons.visibility_off : Icons.visibility),
                    onPressed: () => setState(() => _showPass = !_showPass),
                  ),
                ),
              )),
              // Profiles (phase 3): a new server for everyone on this device, or just for you.
              if (widget.servers.split && _editing == null && !_isMain) ...[
                const SizedBox(height: 12),
                const Text('Who it\'s for', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  ChoiceChip(
                    key: const ValueKey('server-for-everyone'),
                    label: const Text('Everyone on this device'),
                    selected: !_justForMe,
                    onSelected: (_) => setState(() => _justForMe = false),
                  ),
                  ChoiceChip(
                    key: const ValueKey('server-just-for-me'),
                    label: const Text('Just for me'),
                    selected: _justForMe,
                    onSelected: (_) => setState(() => _justForMe = true),
                  ),
                ]),
              ],
              const SizedBox(height: 12),
              const Text('Use it for', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final k in MediaKind.values)
                    FilterChip(
                      key: ValueKey('server-use-${k.name}'),
                      label: Text(k.label),
                      selected: _uses.contains(k),
                      // The kinds this server can't hold are greyed out; the main server always
                      // gives music.
                      onSelected: !_type.can.contains(k) || ((_isMain || editingMain) && k == MediaKind.music)
                          ? null
                          : (on) => setState(() => on ? _uses.add(k) : _uses.remove(k)),
                    ),
                ],
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _messageOk ? Icons.check_circle_outline : Icons.error_outline,
                        color: _messageOk ? Colors.greenAccent : Colors.redAccent,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_message!, key: const ValueKey('server-message'))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('server-test'),
          onPressed: _working ? null : _test,
          child: const Text('Test connection'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('server-save'),
          onPressed: _working ? null : _save,
          child: _working
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(willStream ? 'Connect' : 'Save'),
        ),
      ],
    );
  }
}

/// The warning under the server address when it would use plain http over the internet.
/// [tryHttps]: no scheme was typed, so HomeTunes will try https:// first anyway.
class _HttpWarning extends StatelessWidget {
  final bool tryHttps;
  const _HttpWarning({this.tryHttps = false});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(Icons.lock_open, size: 16, color: Colors.amber),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            tryHttps
                ? 'HomeTunes will try a secure (https) connection first. If the server only offers '
                      'http, it will ask before using it, because your sign-in could be read by others on the way.'
                : 'This address isn\'t secure (http). Outside your home network your sign-in could be '
                      'read by others on the way. Use https:// if your server supports it.',
            style: const TextStyle(fontSize: 12, color: Colors.amber),
          ),
        ),
      ],
    ),
  );
}

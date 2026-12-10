// "Get subtitles" (20 Nov 2026): for a video from a Jellyfin server, ask the PC's subtitle
// service to find subtitles online now, or to make them from the sound (Whisper). Used by the
// Audio and subtitles dialog (computer and phone) and the TV's Audio & subtitles panel.
//
// Found or made subtitles land beside the video on the PC; Jellyfin is told, HomeTunes reads the
// server again, and they're there the next time the video opens.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/video_item.dart';
import '../../services/subtitle_service_client.dart';
import '../../state/remote_videos.dart' show remoteItemOf;
import '../../state/server_videos.dart';
import '../../state/video_library_model.dart';
import '../theme.dart';

/// The actions and their wording, shared by every screen.
class GetSubtitles {
  GetSubtitles._(this.video, this.service, this.servers);

  final VideoItem video;
  final SubtitleServiceClient service;
  final ServerVideosModel servers;

  String get itemId => remoteItemOf(video.id) ?? '';

  /// Null when the video isn't from a server (local files aren't looked after by the PC service).
  static GetSubtitles? of(BuildContext context, String videoId) {
    ServerVideosModel? servers;
    try {
      servers = context.read<ServerVideosModel>();
    } catch (_) {
      return null; // no servers on this device
    }
    final v = context.read<VideoLibraryModel>().byId(videoId);
    if (v == null) return null;
    final service = servers.subtitleServiceFor(v);
    return service == null ? null : GetSubtitles._(v, service, servers);
  }

  static const notAnswering = 'The PC\'s subtitle service isn\'t answering. Is the PC on?';

  /// Null when the PC can't be reached.
  Future<SubtitleServiceStatus?> status() async {
    try {
      return await service.status(itemId);
    } catch (_) {
      return null;
    }
  }

  /// Looks online now and says what happened, in one sentence.
  Future<String> find({bool otherLanguages = false}) async {
    final langs = ['eng', if (otherLanguages) ...['pol', 'spa', 'ger']];
    Map<String, String> r;
    try {
      r = await service.find(itemId, langs: langs);
    } on SubtitleServiceException catch (e) {
      return e.code == 409 ? 'The PC is busy checking every video; try again in a few minutes.' : e.message;
    } catch (_) {
      return notAnswering;
    }
    String names(String state) => [for (final l in langs) if (r[l] == state) subtitleLanguageNames[l] ?? l].join(', ');
    final found = names('found'), had = names('has'), none = names('none');
    if (found.isNotEmpty) unawaited(servers.readServerOf(video));
    final parts = [
      if (found.isNotEmpty) 'Found $found: reopen the video to use them.',
      if (had.isNotEmpty) 'Already has $had.',
      if (none.isNotEmpty) 'None found online for $none.',
      if (r.values.contains('quota')) 'Today\'s free downloads are used up; the PC will try again tomorrow.',
      if (r.values.contains('error')) 'The search didn\'t work this time.',
    ];
    return parts.join(' ');
  }

  /// Asks the PC to make English subtitles from the sound.
  Future<String> make() async {
    try {
      final job = await service.make(itemId);
      return job.state == 'making'
          ? 'Making them on the PC now. A film takes about 15 minutes.'
          : 'Added to the PC\'s list; it makes one video at a time.';
    } on SubtitleServiceException catch (e) {
      return e.message;
    } catch (_) {
      return notAnswering;
    }
  }

  Future<String> stop() async {
    try {
      await service.stop(itemId);
      return 'Stopped';
    } catch (_) {
      return notAnswering;
    }
  }

  /// One line about where things stand, or null when there's nothing to say.
  static String? describe(SubtitleServiceStatus s) {
    final job = s.job;
    if (job != null && job.state != 'stopped') return job.label;
    return switch (s.langs['eng']) {
      'none' => 'No English subtitles found online',
      'found' => 'English subtitles were found online',
      'made' => 'English subtitles were made on the PC',
      'failed' => 'Making them didn\'t work last time',
      _ => null,
    };
  }

  /// Whatever was made or found is in: read the server again once a job finishes.
  void readWhenDone(SubtitleServiceStatus? before, SubtitleServiceStatus now) {
    if ((before?.job?.busy ?? false) && now.job?.state == 'done') unawaited(servers.readServerOf(video));
  }
}

/// The "Get subtitles" part of the Audio and subtitles dialog (computer and phone).
class GetSubtitlesSection extends StatefulWidget {
  const GetSubtitlesSection({super.key, required this.helper});
  final GetSubtitles helper;

  @override
  State<GetSubtitlesSection> createState() => _GetSubtitlesSectionState();
}

class _GetSubtitlesSectionState extends State<GetSubtitlesSection> {
  SubtitleServiceStatus? _status;
  bool _loaded = false, _busy = false;
  String? _message;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_status?.job?.busy ?? false) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await widget.helper.status();
    if (!mounted) return;
    if (s != null) widget.helper.readWhenDone(_status, s);
    setState(() {
      _status = s;
      _loaded = true;
    });
  }

  Future<void> _run(Future<String> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    final msg = await action();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = msg;
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final dim = TextStyle(color: AppColors.textDim, fontSize: 12);
    final s = _status;
    final job = s?.job;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(height: 12),
      const Text('Get subtitles', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      if (!_loaded)
        Text('Asking the PC…', style: dim)
      else if (s == null)
        Text(GetSubtitles.notAnswering, style: dim)
      else ...[
        if (GetSubtitles.describe(s) case final line?) Text(line, style: dim),
        if (job != null && job.busy) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(value: job.state == 'making' && job.percent > 0 ? job.percent / 100 : null),
        ],
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          PopupMenuButton<bool>(
            key: const ValueKey('subtitles-find'),
            enabled: !_busy,
            tooltip: 'Look on Open Subtitles now',
            onSelected: (others) => _run(() => widget.helper.find(otherLanguages: others)),
            itemBuilder: (_) => const [
              PopupMenuItem(value: false, child: Text('English')),
              PopupMenuItem(value: true, child: Text('English, Polish, Spanish and German')),
            ],
            child: IgnorePointer(
              child: OutlinedButton.icon(onPressed: _busy ? null : () {}, icon: const Icon(Icons.search, size: 18),
                  label: const Text('Find online')),
            ),
          ),
          if (job != null && job.busy)
            OutlinedButton.icon(
              key: const ValueKey('subtitles-stop'),
              onPressed: _busy ? null : () => _run(widget.helper.stop),
              icon: const Icon(Icons.stop, size: 18),
              label: const Text('Stop making'),
            )
          else if (s.engine)
            OutlinedButton.icon(
              key: const ValueKey('subtitles-make'),
              onPressed: _busy ? null : () => _run(widget.helper.make),
              icon: const Icon(Icons.record_voice_over_outlined, size: 18),
              label: const Text('Make from the sound'),
            ),
        ]),
        if (s.engine && !(job?.busy ?? false))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Making writes English subtitles from what\'s said (other languages are translated), on the PC.',
                style: dim),
          ),
      ],
      if (_busy) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Working…', style: dim)),
      if (_message != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_message!)),
    ]);
  }
}

/// HomeTunes: what the Windows video drawing noticed (windows/draw_notes.h), for the Playback log.
class VideoDrawNote {
  const VideoDrawNote({this.waits = 0, this.longestWaitMs = 0, this.blackPictures = 0, this.blackMs = 0});

  factory VideoDrawNote.fromMap(Map<Object?, Object?> m) {
    int n(String key) => m[key] is int ? m[key] as int : 0;
    return VideoDrawNote(
        waits: n('waits'), longestWaitMs: n('longestWaitMs'), blackPictures: n('blackPictures'), blackMs: n('blackMs'));
  }

  /// Pictures that had to wait for the one before to be copied, and the longest wait.
  final int waits, longestWaitMs;

  /// Pictures shown black between two ordinary ones, and for how long (0: none).
  final int blackPictures, blackMs;

  /// Told about every note. Set by the app.
  static void Function(VideoDrawNote note)? onNote;
}

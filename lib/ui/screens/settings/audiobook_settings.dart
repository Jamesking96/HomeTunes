// Settings › Audiobooks: skip lengths, starting speed, rewind-on-resume, audiobook folders,
// the genres that mark a file as a book, and the cover shape on the Books tab.
//
// Everything is read from and saved through LibraryModel (settings.json). Changing folders or
// genres makes LibraryModel re-sort which files are books (see BookRules in the state folder).
// The sleep timer for books has its own page (sleep_settings.dart), as the owner asked.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/book_index.dart';
import '../../../state/equalizer_model.dart';
import '../../../state/library_model.dart';
import '../../../state/player_model.dart';
import '../../theme.dart';
import '../../widgets/listening_controls.dart' show SpeedButton;
import '../../widgets/track_tile.dart' show askForName;
import '../equalizer_screen.dart';
import 'library_settings.dart' show AudiobookFoldersSection;
import 'settings_widgets.dart';
import '../../widgets/card_size_button.dart' show CardSizeTile;
import '../../../state/settings/settings_groups.dart' as prefs;

/// Settings › Audiobooks: where books come from and how they play.
class AudiobookSettings extends StatelessWidget {
  const AudiobookSettings({super.key});

  /// Asks for a genre name and adds it to the "means audiobook" list.
  Future<void> _addGenre(BuildContext context) async {
    final lib = context.read<LibraryModel>();
    final name = await askForName(context, title: 'Genre that means "audiobook"');
    if (name == null) return;
    await lib.setBookGenres([...lib.bookGenres, name]);
  }

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<LibraryModel>();
    final listening = context.watch<prefs.ListeningSettings>();
    final eq = context.watch<EqualizerModel>();
    return SettingsPageList(
      intro: 'Audiobooks have their own tab and never show up with your music. Everything in an audiobook folder '
          'is a book; so are .m4b files and files with an audiobook genre in your music folders.',
      children: [
        // --- How the Audiobooks tab shows books (14 Dec 2026) ---
        const SettingsGroupTitle('Audiobooks tab'),
        SettingTarget('books-card-size', child: CardSizeTile(page: prefs.CardPage.audiobooks, what: 'books')),
        // --- Listening: skip amounts, speed, rewind on resume ---
        const SettingsGroupTitle('Listening'),
        SettingTarget(
          'skip-back',
          child: ChoiceTile<int>(
            title: 'Skip back',
            value: listening.skipBackSeconds,
            options: const [5, 10, 15, 30, 45, 60],
            label: (v) => '$v seconds',
            onChanged: (v) => lib.updateListeningSettings(skipBackSeconds: v),
          ),
        ),
        SettingTarget(
          'skip-forward',
          child: ChoiceTile<int>(
            title: 'Skip forward',
            value: listening.skipForwardSeconds,
            options: const [5, 10, 15, 30, 45, 60],
            label: (v) => '$v seconds',
            onChanged: (v) => lib.updateListeningSettings(skipForwardSeconds: v),
          ),
        ),
        SettingTarget(
          'book-speed',
          child: ChoiceTile<double>(
            title: 'Speed for new books',
            subtitle: 'Each book remembers its own speed once you change it',
            value: listening.defaultBookSpeed,
            options: PlayerModel.speeds,
            label: SpeedButton.label,
            onChanged: (v) => lib.updateListeningSettings(defaultBookSpeed: v),
          ),
        ),
        SettingTarget(
          'rewind-resume',
          child: SwitchListTile(
            title: const Text('Rewind a little when resuming'),
            subtitle: const Text('A few seconds after a short pause, up to 30 seconds after a long break'),
            value: listening.rewindOnResume,
            onChanged: (v) => lib.updateListeningSettings(rewindOnResume: v),
          ),
        ),
        // --- Where your audiobooks are: folders and genres ---
        SettingTarget(
          'book-eq',
          child: SwitchListTile(
            title: const Text('Separate equaliser for audiobooks'),
            subtitle: Text(eq.separateBooks
                ? 'Books switch to their own preset (now ${eq.bookPreset.name}) and music switches back.'
                : 'Books use the same equaliser preset as music.'),
            value: eq.separateBooks,
            onChanged: eq.setSeparateBooks,
            secondary: IconButton(
              tooltip: 'Open the equaliser',
              icon: const Icon(Icons.equalizer),
              onPressed: () => openEqualizer(context, forBooks: true),
            ),
          ),
        ),
        const SettingsGroupTitle('Where your audiobooks are'),
        // The same list as Settings › Folders & scanning (0.1.26).
        SettingTarget('book-folders', child: const AudiobookFoldersSection()),
        SettingTarget(
          'book-genres',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text('Genres that mean "audiobook"', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(spacing: 8, runSpacing: 4, children: [
                for (final g in lib.bookGenres)
                  InputChip(
                    label: Text(g),
                    onDeleted: () => lib.setBookGenres([for (final x in lib.bookGenres) if (x != g) x]),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Add'),
                  onPressed: () => _addGenre(context),
                ),
                // "Reset" only appears once the list differs from the built-in one.
                if (!_sameGenres(lib.bookGenres, defaultBookGenres))
                  TextButton(
                    onPressed: () => lib.setBookGenres(List.of(defaultBookGenres)),
                    child: const Text('Reset'),
                  ),
              ]),
            ),
          ]),
        ),
        // --- Look: square or tall covers on the Books tab ---
        const SettingsGroupTitle('Look'),
        SettingTarget(
          'book-covers',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text('Book cover shape', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.crop_square), label: Text('Match music (square)')),
                  ButtonSegment(value: true, icon: Icon(Icons.crop_portrait), label: Text('Book (tall)')),
                ],
                selected: {listening.bookCoversTall},
                onSelectionChanged: (v) => lib.setBookCoversTall(v.first),
              ),
            ),
          ]),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text('The sleep timer for books is under Settings › Sleep timer.',
              style: TextStyle(color: AppColors.textDim, fontSize: 13)),
        ),
      ],
    );
  }

  /// True when both lists hold the same genres in the same order.
  static bool _sameGenres(List<String> a, List<String> b) =>
      a.length == b.length && [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);
}

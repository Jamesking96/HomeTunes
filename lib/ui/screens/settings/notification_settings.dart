// Settings › Notifications (0.2.18; the user, 15 Nov 2026: "create a new tab with standard
// notification settings that control how and when each of the notifications we have set").
//
// Each notice HomeTunes shows can be shown as usual, kept quiet (smaller, or only when it
// matters: each one says what that means for it) or turned off: the messages at the bottom, the
// "Reading a server" card, Update available, What's new, No internet, and download messages.
// Then: how long a message at the bottom stays up, where the server card sits, and whether
// problems ("Couldn't…") always show. These are this device's own choices (NotificationSettings
// in settings_groups.dart); the notices read them from NotificationSettings.active.
//
// The playing-now notification on a phone or TV (and the media controls on a computer) aren't
// here: they're how the music is paused and skipped from outside HomeTunes.
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/library_model.dart';
import '../../../state/settings/settings_groups.dart';
import 'settings_widgets.dart';

class NotificationSettingsPage extends StatelessWidget {
  const NotificationSettingsPage({super.key});

  static String levelLabel(NoticeLevel l) => switch (l) {
        NoticeLevel.show => 'Show',
        NoticeLevel.quiet => 'Quiet',
        NoticeLevel.off => 'Off',
      };

  static String placeLabel(ServerCardPlace p) => switch (p) {
        ServerCardPlace.usual => 'As usual',
        ServerCardPlace.top => 'Top right',
        ServerCardPlace.bottom => 'Bottom right',
      };

  @override
  Widget build(BuildContext context) {
    final n = context.read<LibraryModel>().settings.notices;
    return ListenableBuilder(
      listenable: n,
      builder: (context, _) => SettingsPageList(
        intro: 'Choose which messages HomeTunes shows. Quiet keeps a message small, or shows it only when it '
            'matters. These choices are this device\'s own.',
        children: [
          const SettingsGroupTitle('Each message'),
          for (final k in NoticeKind.values)
            SettingTarget(
              'notice-${k.name}',
              child: ChoiceTile<NoticeLevel>(
                title: k == NoticeKind.downloads ? 'Download messages' : k.title,
                subtitle: '${k.about}\nQuiet: ${k.quiet}.',
                value: n.levelOf(k),
                options: NoticeLevel.values,
                label: levelLabel,
                onChanged: (v) => n.setLevel(k, v),
              ),
            ),
          const SettingsGroupTitle('How they show'),
          SettingTarget(
            'notice-seconds',
            child: ChoiceTile<int>(
              title: 'How long messages stay up',
              subtitle: 'Messages at the bottom close by themselves after this.',
              value: n.popupSeconds,
              options: NotificationSettings.popupChoices,
              label: (s) => '$s seconds',
              onChanged: (v) => n.update(popupSeconds: v),
            ),
          ),
          SettingTarget(
            'notice-card-place',
            child: ChoiceTile<ServerCardPlace>(
              title: 'Where the server card sits',
              subtitle: 'As usual: bottom right on a computer or phone, top right on a TV.',
              value: n.serverCardPlace,
              options: ServerCardPlace.values,
              label: placeLabel,
              onChanged: (v) => n.update(place: v),
            ),
          ),
          SettingTarget(
            'notice-errors',
            child: SwitchListTile(
              title: const Text('Problems always show'),
              subtitle: const Text('Messages saying something went wrong ("Couldn\'t…") still show when a kind of '
                  'message is off.'),
              value: n.errorsAlwaysShow,
              onChanged: (v) => n.update(errorsAlwaysShow: v),
            ),
          ),
        ],
      ),
    );
  }
}

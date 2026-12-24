// Settings › Digital Books (24 Dec 2026): how the Digital Books tab shows its covers, and the way to the
// server they come from. Not on a TV, which has no Digital Books tab (tvHiddenPages).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/settings/settings_groups.dart' as prefs;
import '../../nav.dart';
import '../../widgets/card_size_button.dart' show CardSizeTile;
import 'settings_widgets.dart';

class ComicsSettings extends StatelessWidget {
  const ComicsSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final layout = context.watch<prefs.LayoutSettings>();
    return SettingsPageList(children: [
        const SettingsGroupTitle('Digital Books tab'),
        SettingTarget('comics-card-size', child: CardSizeTile(page: prefs.CardPage.comics, what: 'covers')),
        const SettingsGroupTitle('Reading'),
        SettingTarget(
          'comics-two-pages',
          child: SwitchListTile(
            key: const ValueKey('comics-two-pages'),
            title: const Text('Two pages side by side'),
            subtitle: const Text('Like an open book, when the window is wide enough. The cover and pictures that already '
                'cover two pages stay on their own. Just for this device.'),
            value: layout.comicsTwoPages,
            onChanged: layout.setComicsTwoPages,
          ),
        ),
        const SettingsGroupTitle('Server'),
        ListTile(
          key: const ValueKey('comics-servers'),
          leading: const Icon(Icons.dns_outlined),
          title: const Text('Where they come from'),
          subtitle: const Text('Your Jellyfin server\'s Books library: switch it on, read it again or choose libraries.'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.read<AppNav>().openSettings('server', setting: 'comics-server'),
        ),
      ]);
  }
}

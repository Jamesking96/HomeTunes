// Settings › Manga & comics (24 Dec 2026): how the Manga tab shows its covers, and the way to the
// server they come from. Not on a TV, which has no Manga tab (tvHiddenPages).
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/settings/settings_groups.dart' as prefs;
import '../../nav.dart';
import '../../widgets/card_size_button.dart' show CardSizeTile;
import 'settings_widgets.dart';

class ComicsSettings extends StatelessWidget {
  const ComicsSettings({super.key});

  @override
  Widget build(BuildContext context) => SettingsPageList(children: [
        const SettingsGroupTitle('Manga tab'),
        SettingTarget('comics-card-size', child: CardSizeTile(page: prefs.CardPage.comics, what: 'covers')),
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

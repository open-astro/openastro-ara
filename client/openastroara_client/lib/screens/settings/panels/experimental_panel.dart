import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../state/simple_mode_state.dart';
import '../../../theme/ara_colors.dart';
import '../../../util/friendly_error.dart';
import '../../../widgets/settings/settings_row.dart';

/// Settings → System → Experimental: features still being built, off by
/// default. Simple Mode is saved on this computer only; Permanent pier is the
/// rig's site setting, the same switch as Settings › Location & sky (#1565).
class ExperimentalPanel extends ConsumerWidget {
  const ExperimentalPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final on = ref.watch(simpleModeFeatureProvider).value ?? false;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const SettingsSectionHeader('Experimental'),
        Text(
          'Features that are still being built. They may change or go away. '
          'Simple Mode only affects this computer.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: AraColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Simple Mode'),
          subtitle: const Text(
            'An image-first screen with only the controls you need tonight. '
            'Adds a Simple Mode button to the top bar, beside Night mode.',
          ),
          value: on,
          onChanged: (v) => ref.read(simpleModeFeatureProvider.notifier).set(v),
        ),
        if (on)
          SwitchListTile(
            key: const Key('experimental-permanent-pier'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Permanent pier'),
            subtitle: const Text(
              'The mount stays polar aligned, so Preflight skips polar '
              'alignment.',
            ),
            value: ref.watch(simplePermanentPierProvider).value ?? false,
            onChanged: (v) async {
              final messenger = ScaffoldMessenger.of(context);
              final l10n = context.l10n;
              try {
                await ref.read(simplePermanentPierProvider.notifier).set(v);
              } catch (e) {
                // A refused switch-off: the switch shows the rig's value again.
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      friendlyError(l10n, e, action: l10n.actionSave),
                    ),
                  ),
                );
              }
            },
          ),
      ],
    );
  }
}

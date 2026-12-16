import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../l10n/l10n.dart';
import '../../../state/app_locale_state.dart';
import '../../../theme/ara_colors.dart';

/// Settings → System → Language: Simple Mode's choice of the app language, for
/// the full UI.
class AppLanguagePanel extends ConsumerWidget {
  const AppLanguagePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final picked = ref.watch(appLocaleProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: SegmentedButton<String>(
            key: const Key('app-language'),
            showSelectedIcon: false,
            segments: [
              for (final (id, _, name) in appLanguages)
                ButtonSegment(
                  value: id,
                  label: Text(name ?? l10n.shellLanguageSystem),
                ),
            ],
            selected: {appLanguages.firstWhere((l) => l.$2 == picked).$1},
            onSelectionChanged: (s) => ref
                .read(appLocaleProvider.notifier)
                .set(appLanguages.firstWhere((l) => l.$1 == s.single).$2),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.settingsLanguageHint,
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
        ),
      ],
    );
  }
}

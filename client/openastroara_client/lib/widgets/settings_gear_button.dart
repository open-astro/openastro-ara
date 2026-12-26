import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n.dart';
import '../state/app_shell_state.dart';
import '../state/settings/settings_nav.dart';
import '../theme/ara_colors.dart';
import 'update_dot.dart';

/// Top-bar gear that opens Settings. Settings left the nav rail, which keeps
/// the night's workflow only (Planning → Checklist → Sequence → Live); the gear is lit
/// while Settings is showing.
class SettingsGearButton extends ConsumerWidget {
  const SettingsGearButton({super.key, this.style});

  /// Its neighbours' style.
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(selectedTabIndexProvider) == kOptionsTabIndex;
    return IconButton(
      style: style,
      icon: UpdateDot(
        child: Icon(open ? Icons.settings : Icons.settings_outlined,
            size: 22, color: open ? AraColors.accentInfo : null),
      ),
      tooltip: withUpdate(
        ref,
        context.l10n.appShellTabSettings,
        context.l10n.softwareReady,
      ),
      onPressed: () =>
          ref.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex),
    );
  }
}

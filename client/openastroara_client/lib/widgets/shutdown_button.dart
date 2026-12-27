import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/l10n.dart';
import '../models/end_night.dart';
import '../state/shutdown_state.dart';
import '../state/ws/ws_providers.dart';
import '../theme/ara_colors.dart';

/// Shuts down or restarts the rig's computer (#1901): directly right of the
/// settings gear in both looks. A press only opens the window, which asks.
/// While the rig takes its steps it is lit, with a dot, and opens the progress.
class ShutdownButton extends ConsumerWidget {
  const ShutdownButton({super.key, this.style});

  /// Its neighbours' style.
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final (going, then) = ref.watch(
      shutdownProvider.select((s) => (s.goesOn, s.then)),
    );
    final linkUp = ref.watch(serverLinkUpProvider);
    const icon = Icon(Icons.power_settings_new, size: 22);
    return IconButton(
      key: const Key('shutdown-button'),
      style: style,
      color: going ? AraColors.accentInfo : null,
      icon: going
          ? const Badge(
              key: Key('shutdown-going'),
              smallSize: 8,
              backgroundColor: AraColors.accentInfo,
              child: icon,
            )
          : icon,
      tooltip: going
          ? switch (then) {
              ShutdownThen.shutDown => l.shutdownTipGoing,
              ShutdownThen.restart => l.shutdownTipRestarting,
              ShutdownThen.keepOn => l.shutdownTipEnding,
            }
          : linkUp
          ? l.shutdownTip
          : l.shutdownTipNoRig,
      onPressed: going || linkUp
          ? () => ref.read(shutdownProvider.notifier).show()
          : null,
    );
  }
}

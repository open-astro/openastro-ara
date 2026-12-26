import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/software_state.dart';
import '../theme/ara_colors.dart';

/// The quiet sign that something new can be installed on the rig's SBC: on
/// Settings, and there on the way to "Software & updates". Grey-white, not a
/// colour: an update that waits is no state of the rig.
class UpdateDot extends ConsumerWidget {
  const UpdateDot({super.key, this.child});

  /// What it sits on; null: it stands alone in a row.
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final child = this.child;
    if (!ref.watch(updateWaitsProvider)) {
      return child ?? const SizedBox.shrink();
    }
    return Badge(
      key: const Key('update-dot'),
      smallSize: 8,
      backgroundColor: AraColors.textPrimary,
      child: child,
    );
  }
}

/// The dot in words, for the tooltip of the button it sits on.
String withUpdate(WidgetRef ref, String tooltip, String ready) =>
    ref.watch(updateWaitsProvider) ? '$tooltip. $ready' : tooltip;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guider_status.dart';
import '../../state/guider/guider_state.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../state/settings/settings_nav.dart';
import '../../state/ws/ws_providers.dart';
import '../../l10n/l10n.dart';
import '../equipment_chip.dart';
import '../status_indicator.dart';

/// Maps the guider's async status to the chip's status dot. Pure so the
/// mapping is unit-testable. `loading` reads as *info* (a connect/poll is in
/// flight), `error` as *error*, and a resolved status delegates to
/// [guiderStatusLevel].
StatusLevel guiderChipLevel(AsyncValue<GuiderStatus?> async) {
  return async.when(
    data: guiderStatusLevel,
    loading: () => StatusLevel.info,
    error: (_, _) => StatusLevel.error,
  );
}

/// The status dot for a resolved [GuiderStatus]: the link state, with the
/// runtime phase overriding it when connected (a lost star is a warning,
/// amber; calibrating, settling or dithering is changing, blue). A guider
/// without its camera is not a healthy one (#1871): red.
StatusLevel guiderStatusLevel(GuiderStatus? status) {
  if (status == null) return StatusLevel.disconnected;
  switch (status.connectionState) {
    case GuiderConnectionState.connected:
      if (status.cameraGone) return StatusLevel.error;
      switch (status.runtimeState) {
        case GuiderRuntimeState.starLost:
          // A warning: the guider is still looking, and a cloud passing often
          // brings the star back (DESIGN.md status rule).
          return StatusLevel.busy;
        case GuiderRuntimeState.calibrating:
        case GuiderRuntimeState.dithering:
        case GuiderRuntimeState.settling:
        case GuiderRuntimeState.looping:
        case GuiderRuntimeState.starSelected:
        case GuiderRuntimeState.assistant:
        case GuiderRuntimeState.paused:
          // On its way, or paused by Ara (a solve, a flip): blue, distinct
          // from a healthy green guide (DESIGN.md status rule).
          return StatusLevel.changing;
        case GuiderRuntimeState.guiding:
          // Working normally: blinking green.
          return StatusLevel.active;
        case GuiderRuntimeState.stopped:
          return StatusLevel.connected;
        case GuiderRuntimeState.unknown:
          // Connected but runtime not yet polled — info, not a misleading green.
          return StatusLevel.info;
      }
    case GuiderConnectionState.connecting:
      return StatusLevel.info;
    case GuiderConnectionState.waiting:
      return StatusLevel.waiting;
    case GuiderConnectionState.error:
      return StatusLevel.error;
    case GuiderConnectionState.disconnected:
    case GuiderConnectionState.unknown:
      return StatusLevel.disconnected;
  }
}

/// §25.3 GUIDE chip, live. Watches [guiderStatusProvider] for the status dot and
/// opens the guider Settings panel on tap, like the other device chips.
class GuiderChip extends ConsumerWidget {
  const GuiderChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // What changed while the link was lost, such as a restart of the rig's
    // computer, is read once it is back: the rig pushes no guider link.
    ref.listen(serverLinkUpProvider, (was, up) {
      if (was == false && up) {
        unawaited(ref.read(guiderStatusProvider.notifier).refresh());
      }
    });
    // Stale-guard: grey the dot when the server link is down (last status stale).
    final level = ref.watch(serverLinkUpProvider)
        ? guiderChipLevel(ref.watch(guiderStatusProvider))
        : StatusLevel.disconnected;
    // Simple Mode's strip names the guide camera (its Guide mode has the target).
    final simple = EquipmentChipHideDisconnected.of(context);
    return EquipmentChip(
      icon: simple ? Icons.videocam_outlined : Icons.gps_fixed,
      label: simple ? context.l10n.deviceGuiderCamera : context.l10n.equipmentChipName('guider'),
      status: level,
      waiting: context.l10n.equipmentWaiting(EquipmentDeviceType.guider.name),
      onTap: () => openSettingsPanel(ref, 'eq.guider'),
    );
  }
}

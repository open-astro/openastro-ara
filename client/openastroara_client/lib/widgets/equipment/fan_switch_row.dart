import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/switch_device.dart';
import '../../theme/ara_colors.dart';
import '../../state/equipment/camera_state.dart';
import '../../state/equipment/switch_state.dart';
import '../../state/settings/cooling_fan_state.dart';
import '../../util/friendly_error.dart';
import '../../l10n/l10n.dart';

/// Cooling-fan control for the switch port the profile designates as the
/// camera's cooling fan (#1700).
///
/// Hidden entirely when none is designated and connected. Safety: turning
/// the fan off while the TEC is cooling is refused by the DAEMON (#1065 — the
/// fan vents the TEC's heat sink, and cooling with the fan off can damage the
/// camera); the 409's reason is what this row shows. The row itself is UX only.
class FanSwitchRow extends ConsumerWidget {
  const FanSwitchRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final switches = ref
        .watch(switchListProvider)
        .maybeWhen(data: (v) => v, orElse: () => const <SwitchDevice>[]);
    // The same device/port rule the daemon's CoolingFanInterlock applies, so
    // this row shows exactly the port the server syncs and guards.
    final fan = findCoolingFanPort(
      switches,
      ref.watch(coolingFanProvider).value ?? CoolingFan.none,
    );
    // Only a boolean (on/off, range [0,1]) Fan port renders as a toggle — a
    // PWM/value fan port would be silently forced to full on/off otherwise.
    if (fan == null || !fan.port.isBoolean) return const SizedBox.shrink();

    // Label only — the fan-off refusal lives in the daemon (409 shown by
    // _toggle); here an unknown cooler state just drops the hint.
    final cooling = ref
        .watch(cameraStatusProvider)
        .maybeWhen(data: (v) => v?.coolerOn ?? false, orElse: () => false);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              cooling
                  ? context.l10n.coolingFanNeeded
                  : context.l10n.coolingFan,
            ),
          ),
          Switch(
            // Same boolean-state threshold as _PortRow's toggle, so the two
            // renderings of this port can never disagree.
            value: fan.port.value >= 0.5,
            onChanged: (on) => _toggle(context, ref, fan, on),
          ),
        ],
      ),
    );
  }

  Future<void> _toggle(
    BuildContext context,
    WidgetRef ref,
    ({SwitchDevice device, SwitchPort port}) fan,
    bool on,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final ok = await ref
          .read(switchListProvider.notifier)
          .setValue(
            deviceId: fan.device.deviceId,
            portId: fan.port.id,
            value: on ? 1.0 : 0.0,
          );
      if (!ok && context.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(context.l10n.coolingFanBusy)),
        );
      }
    } catch (e) {
      // A failed switch write must surface (mirror EquipmentSwitchPanel's
      // _PortRow) — otherwise the fire-and-forget onChanged swallows it and
      // the tap silently fails to flip.
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${context.l10n.errorCouldnt(context.l10n.actionSetFan)}: '
            '${failureReason(context.l10n, e)}',
          ),
          backgroundColor: AraColors.accentError,
        ),
      );
    }
  }
}

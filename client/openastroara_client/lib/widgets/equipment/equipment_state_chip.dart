import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/equipment_device_status.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../theme/ara_colors.dart';

/// Connection-state pill for the single-instance equipment panels, keyed on the
/// shared [EquipmentConnectionState]. (Switch keeps its own chip — it predates
/// this shared enum and uses a distinct multi-instance state type.)
class EquipmentStateChip extends StatelessWidget {
  final EquipmentConnectionState state;
  const EquipmentStateChip({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final (color, text) = switch (state) {
      EquipmentConnectionState.connected => (AraColors.accentConnected, l10n.shellConnected),
      EquipmentConnectionState.connecting => (AraColors.accentInfo, l10n.equipmentConnectingChip),
      EquipmentConnectionState.waiting => (
        AraColors.accentInfo,
        l10n.equipmentWaitingChip,
      ),
      EquipmentConnectionState.error => (AraColors.accentError, l10n.equipmentErrorChip),
      EquipmentConnectionState.disconnected =>
        (AraColors.textSecondary, l10n.monitorDisconnected),
      EquipmentConnectionState.unknown => (AraColors.textSecondary, l10n.guiderStateUnknown),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}

/// The body of a device's card while the rig waits for it (#1901): what for, and
/// that nobody has to do anything.
class EquipmentWaitingNote extends StatelessWidget {
  const EquipmentWaitingNote(this.device, {super.key});

  final EquipmentDeviceType device;

  @override
  Widget build(BuildContext context) => Text(
    '${context.l10n.equipmentWaiting(device.name)}. '
    '${context.l10n.equipmentWaitingDetail}',
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: AraColors.textSecondary),
  );
}

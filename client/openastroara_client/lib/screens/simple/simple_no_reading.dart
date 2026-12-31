import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../models/equipment_device_status.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;
import '../../theme/ara_colors.dart';
import '../../theme/ara_metrics.dart';
import 'simple_device_windows.dart' show SimpleWindowButton;

/// In a device window that has no state to show, why: the app has no link to
/// the rig, the device does not answer, it connects, the rig waits for it
/// (#1901), or it is not connected.
class SimpleNoReading extends StatelessWidget {
  const SimpleNoReading(
    this.device, {
    super.key,
    this.old,
    this.state,
    this.onStop,
  });

  final EquipmentDeviceType device;

  /// The device's reading is old; [state] says nothing then.
  final OldReading? old;
  final EquipmentConnectionState? state;

  /// The device moved when it was last read: its window keeps a Stop, whatever
  /// became of the reading.
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final failed =
        old == OldReading.readFailed ||
        old == null && state == EquipmentConnectionState.error;
    final words = Text(
      failed
          ? switch (device) {
              EquipmentDeviceType.weather ||
              EquipmentDeviceType.safetyMonitor => l10n.deviceSensorReadFailed,
              EquipmentDeviceType.dome => l10n.deviceDomeReadFailed,
              _ => l10n.equipmentReadFailed(device.name),
            }
          : old == OldReading.linkDown
          ? l10n.shellRigNotConnected
          : switch (state) {
              EquipmentConnectionState.connecting => l10n.deviceConnecting,
              EquipmentConnectionState.waiting =>
                '${l10n.equipmentWaiting(device.name)}. '
                    '${l10n.equipmentWaitingDetail}',
              _ => l10n.deviceNotConnected,
            },
      style: failed
          ? kSimpleText.copyWith(color: AraColors.errorText)
          : AraText.caption,
    );
    if (onStop == null) return words;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AraSpace.s8,
      children: [
        words,
        SimpleWindowButton(
          key: const Key('simple-old-reading-stop'),
          label: l10n.deviceStop,
          fill: AraColors.emergencyStop,
          onTap: onStop,
        ),
      ],
    );
  }
}

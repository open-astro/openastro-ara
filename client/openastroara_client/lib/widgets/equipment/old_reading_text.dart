import '../../l10n/l10n.dart';
import '../../state/equipment/live_reading.dart';
import '../../state/settings/equipment_connection_state.dart'
    show EquipmentDeviceType;

/// Why there is no state of [device] to show, in the words of both looks.
String oldReadingText(
  AppLocalizations l10n,
  OldReading old,
  EquipmentDeviceType device,
) => switch (old) {
  OldReading.linkDown => l10n.shellRigNotConnected,
  OldReading.unread => l10n.deviceReading,
  OldReading.readFailed => switch (device) {
    EquipmentDeviceType.weather ||
    EquipmentDeviceType.safetyMonitor => l10n.deviceSensorReadFailed,
    EquipmentDeviceType.dome => l10n.deviceDomeReadFailed,
    // A Connect or Disconnect that failed is such an error too.
    EquipmentDeviceType.guider => l10n.guiderCardUnreachable,
    _ => l10n.equipmentReadFailed(device.name),
  },
};

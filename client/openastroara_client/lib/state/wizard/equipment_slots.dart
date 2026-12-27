import '../../models/profile_draft.dart';
import '../settings/equipment_connection_state.dart';

/// The one-device slots of the "Your equipment" step, by device type. Switches
/// are a list of their own ([EquipmentSlots.switchDeviceIds]).
extension EquipmentSlotAccess on EquipmentSlots {
  String? of(EquipmentDeviceType t) => switch (t) {
    EquipmentDeviceType.camera => cameraDeviceId,
    EquipmentDeviceType.mount => mountDeviceId,
    EquipmentDeviceType.filterWheel => filterWheelDeviceId,
    EquipmentDeviceType.focuser => focuserDeviceId,
    EquipmentDeviceType.rotator => rotatorDeviceId,
    EquipmentDeviceType.dome => domeDeviceId,
    EquipmentDeviceType.weather => observingConditionsDeviceId,
    EquipmentDeviceType.safetyMonitor => safetyMonitorDeviceId,
    EquipmentDeviceType.flatPanel => flatPanelDeviceId,
    EquipmentDeviceType.guider || EquipmentDeviceType.switchDevice => null,
  };

  void assign(EquipmentDeviceType t, String? id) {
    switch (t) {
      case EquipmentDeviceType.camera:
        cameraDeviceId = id;
      case EquipmentDeviceType.mount:
        mountDeviceId = id;
      case EquipmentDeviceType.filterWheel:
        filterWheelDeviceId = id;
      case EquipmentDeviceType.focuser:
        focuserDeviceId = id;
      case EquipmentDeviceType.rotator:
        rotatorDeviceId = id;
      case EquipmentDeviceType.dome:
        domeDeviceId = id;
      case EquipmentDeviceType.weather:
        observingConditionsDeviceId = id;
      case EquipmentDeviceType.safetyMonitor:
        safetyMonitorDeviceId = id;
      case EquipmentDeviceType.flatPanel:
        flatPanelDeviceId = id;
      case EquipmentDeviceType.guider || EquipmentDeviceType.switchDevice:
        break;
    }
  }
}

/// Payloads of the equipment events, with every field the daemon sends
/// (EquipmentEventWireTest pins the same fields on the C# side).
Map<String, dynamic> equipmentState(String deviceType, [String state = 'connected']) => {
      'device_type': deviceType,
      'device_id': 'd',
      'device_name': 'Test Device',
      'state': state,
    };

Map<String, dynamic> equipmentFault(String deviceType, String kind) => {
      'device_type': deviceType,
      'device_id': 'dev-1',
      'device_name': 'Test Device',
      'kind': kind,
      'details': '3 probes failed',
      'detected_utc': '2026-07-10T04:00:00.0000000Z',
    };

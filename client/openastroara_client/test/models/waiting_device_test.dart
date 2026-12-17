import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/dome_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/flat_panel_status.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/models/rotator_status.dart';
import 'package:openastroara/models/safety_monitor_status.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/models/weather_status.dart';

/// `waiting_for_device` (#1901): the rig tries the device again by itself.
void main() {
  final devices = <String, Enum Function(Map<String, dynamic>)>{
    'camera': (j) => CameraStatus.fromJson(j).connectionState,
    'mount': (j) => MountStatus.fromJson(j).connectionState,
    'focuser': (j) => FocuserStatus.fromJson(j).connectionState,
    'filter wheel': (j) => FilterWheelStatus.fromJson(j).connectionState,
    'rotator': (j) => RotatorStatus.fromJson(j).connectionState,
    'flat panel': (j) => FlatPanelStatus.fromJson(j).connectionState,
    'dome': (j) => DomeStatus.fromJson(j).connectionState,
    'weather': (j) => WeatherStatus.fromJson(j).connectionState,
    'safety monitor': (j) => SafetyMonitorStatus.fromJson(j).connectionState,
    'switch': (j) => SwitchDevice.fromJson({'alpaca_device_number': 0, ...j}).connectionState,
    'guider': (j) => GuiderStatus.fromJson(j).connectionState,
  };

  test('a pause and a try of the rig read as one wait, for every device', () {
    devices.forEach((device, read) {
      for (final state in ['error', 'connecting']) {
        expect(read({'state': state, 'waiting_for_device': true}).name, EquipmentConnectionState.waiting.name,
            reason: '$device, $state');
      }
    });
  });

  test('without the field, as from an older rig, and once the wait is over the state stands as sent', () {
    devices.forEach((device, read) {
      for (final state in ['error', 'connecting', 'connected', 'disconnected']) {
        expect(read({'state': state}).name, state, reason: device);
        expect(read({'state': state, 'waiting_for_device': false}).name, state, reason: device);
      }
      expect(read({'state': 'connected', 'waiting_for_device': true}).name, 'connected', reason: device);
    });
  });
}

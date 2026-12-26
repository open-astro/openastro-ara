import 'package:flutter/foundation.dart';

// Client mirror of the daemon's multi-instance Switch surface
// (`GET /api/v1/equipment/switch` → `SwitchDto[]`). Each connected ASCOM Switch
// device is addressed by its `alpaca_device_number` (the `{n}` in
// `/api/v1/equipment/switch/{id}`); a device exposes one or more ports.

/// Connection state token, lowercased to match the daemon's `EquipmentConnectionState`
/// serialization. `unknown` is a client-only fallback for an unrecognized token.
enum SwitchConnectionState { disconnected, connecting, connected, error, waiting, unknown }

SwitchConnectionState _connectionFromWire(String? token, {required bool waiting}) {
  switch (token) {
    case 'disconnected':
      return SwitchConnectionState.disconnected;
    case 'connecting' || 'error' when waiting:
      return SwitchConnectionState.waiting;
    case 'connecting':
      return SwitchConnectionState.connecting;
    case 'connected':
      return SwitchConnectionState.connected;
    case 'error':
      return SwitchConnectionState.error;
    default:
      return SwitchConnectionState.unknown;
  }
}

/// One port (sub-switch) of a Switch device. Boolean ports report `min == 0`,
/// `max == 1`; value ports (PWM/dimmable) carry a real range.
class SwitchPort {
  final int id;
  final String name;
  final double value;
  final double min;
  final double max;
  final bool canWrite;

  /// The device's step size (ASCOM `SwitchStep`); 0 = unknown, as from a
  /// daemon older than #1680.
  final double step;

  /// The place of the port among the writable ones, as the daemon counts them
  /// for a Set Switch Value step. Null for a read-only port, for a place that
  /// the daemon is not sure of, and from an older daemon.
  final int? writableIndex;

  const SwitchPort({
    required this.id,
    required this.name,
    required this.value,
    required this.min,
    required this.max,
    required this.canWrite,
    this.step = 0,
    this.writableIndex,
  });

  /// Display name, falling back to the port selector when the driver reports
  /// no name — an unnamed rail must still be distinguishable from its siblings.
  String get label => name.isEmpty ? 'Port $id' : name;

  /// A two-state on/off port (range [0,1]) as opposed to a value/PWM port. ASCOM
  /// hardware can report the bounds with float noise (e.g. 0.9999999), so compare
  /// with a small epsilon rather than `==`. (A 0..1 PWM port is indistinguishable
  /// from boolean on min/max alone, so the UI treats any [0,1] range as a toggle,
  /// whatever its [step].)
  bool get isBoolean => min.abs() < 1e-6 && (max - 1).abs() < 1e-6;

  factory SwitchPort.fromJson(Map<String, dynamic> json) {
    double dbl(String key) => (json[key] as num?)?.toDouble() ?? 0;
    // id is the port selector for setValue — surface a malformed/missing one
    // (debug assert + release log) rather than silently writing to port 0.
    final rawId = json['id'];
    assert(rawId is num, 'SwitchPort is missing its id — the port selector');
    if (rawId is! num) {
      debugPrint('[switch] SwitchPort missing id — falling back to 0 (the port selector)');
    }
    return SwitchPort(
      id: (rawId as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      value: dbl('value'),
      min: dbl('min'),
      max: dbl('max'),
      canWrite: json['can_write'] as bool? ?? false,
      step: dbl('step'),
      writableIndex: (json['writable_index'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SwitchPort &&
          other.id == id &&
          other.name == name &&
          other.value == value &&
          other.min == min &&
          other.max == max &&
          other.canWrite == canWrite &&
          other.step == step &&
          other.writableIndex == writableIndex);

  @override
  int get hashCode => Object.hash(id, name, value, min, max, canWrite, step, writableIndex);
}

/// A connected (or known-but-disconnected) Switch device and its ports.
class SwitchDevice {
  final String deviceId;
  final int alpacaDeviceNumber;
  final String name;
  final SwitchConnectionState connectionState;
  final List<SwitchPort> ports;

  const SwitchDevice({
    required this.deviceId,
    required this.alpacaDeviceNumber,
    required this.name,
    required this.connectionState,
    required this.ports,
  });

  bool get isConnected => connectionState == SwitchConnectionState.connected;

  /// It did not answer after the rig's boot, and the rig keeps trying.
  bool get isWaiting => connectionState == SwitchConnectionState.waiting;

  factory SwitchDevice.fromJson(Map<String, dynamic> json) {
    final rawPorts = json['ports'];
    final ports = rawPorts is List
        ? rawPorts
            .whereType<Map<String, dynamic>>()
            .map(SwitchPort.fromJson)
            .toList(growable: false)
        : const <SwitchPort>[];
    // alpaca_device_number is the SOLE address key for the multi-switch feature —
    // a missing/garbled value would collide two devices on address 0. The daemon
    // always sends it; assert in debug (mirroring _parseType's default) so schema
    // drift surfaces immediately, while release still degrades to 0 rather than
    // crashing the list.
    final rawDeviceNumber = json['alpaca_device_number'];
    assert(rawDeviceNumber is num,
        'SwitchDto is missing alpaca_device_number — the multi-switch address key');
    if (rawDeviceNumber is! num) {
      debugPrint('[switch] SwitchDto missing alpaca_device_number — falling back to '
          '0 (distinct switches may collide on the same address)');
    }
    return SwitchDevice(
      deviceId: json['device_id'] as String? ?? '',
      alpacaDeviceNumber: (rawDeviceNumber as num?)?.toInt() ?? 0,
      name: json['name'] as String? ?? '',
      connectionState: _connectionFromWire(
        json['state'] as String?,
        waiting: json['waiting_for_device'] == true,
      ),
      ports: ports,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SwitchDevice &&
          other.deviceId == deviceId &&
          other.alpacaDeviceNumber == alpacaDeviceNumber &&
          other.name == name &&
          other.connectionState == connectionState &&
          listEquals(other.ports, ports));

  @override
  int get hashCode => Object.hash(
        deviceId,
        alpacaDeviceNumber,
        name,
        connectionState,
        Object.hashAll(ports),
      );
}

/// The switch port the profile designates as the camera's cooling fan (#1700):
/// the switch's Alpaca `UniqueId` and the port's id. Both null = none.
@immutable
class CoolingFan {
  final String? deviceId;
  final int? portId;
  const CoolingFan({this.deviceId, this.portId});

  static const none = CoolingFan();
  bool get isNone => deviceId == null;

  factory CoolingFan.fromJson(Map<String, dynamic> json) => CoolingFan(
        deviceId: json['device_id'] as String?,
        portId: (json['port_id'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {'device_id': deviceId, 'port_id': portId};

  @override
  bool operator ==(Object other) =>
      other is CoolingFan &&
      other.deviceId == deviceId &&
      other.portId == portId;

  @override
  int get hashCode => Object.hash(deviceId, portId);
}

/// The designated [fan] when its switch is *connected* and the port writable,
/// or null.
///
/// The client's copy of the daemon's fan-port rule (`CoolingFanInterlock`
/// server-side, #1065) — used only to decide whether to SHOW the Settings fan
/// toggle (FanSwitchRow); the sync and the fan-off interlock themselves run
/// in the daemon.
({SwitchDevice device, SwitchPort port})? findCoolingFanPort(
    List<SwitchDevice> switches, CoolingFan fan) {
  for (final device in switches) {
    if (!device.isConnected) continue;
    for (final port in device.ports) {
      if (isCoolingFanPort(device, port, fan) && port.canWrite) {
        return (device: device, port: port);
      }
    }
  }
  return null;
}

/// Whether [port] on [device] is the designated [fan] (mirrors the daemon's
/// rule).
bool isCoolingFanPort(SwitchDevice device, SwitchPort port, CoolingFan fan) =>
    device.deviceId == fan.deviceId && port.id == fan.portId;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/flat_panel_status.dart';
import 'device_command_state.dart';
import 'equipment_device_state.dart';
import 'flat_panel_state.dart';

/// A flat panel change, for both presentations (ADR 0013). The cover and the
/// light are two commands: the light can be asked for while the cover still
/// travels, and the daemon holds it until the cover rests.
abstract class _FlatPanelCommandNotifier<T>
    extends DeviceCommandNotifier<T, FlatPanelStatus> {
  // The panel as it read when the command was sent.
  FlatPanelStatus? _atSend;

  Future<bool> _apply({bool? openCover, bool? lightOn, int? brightness}) {
    _atSend = ref.read(flatPanelProvider).value;
    return ref
        .read(flatPanelProvider.notifier)
        .apply(openCover: openCover, lightOn: lightOn, brightness: brightness);
  }

  @override
  ProviderListenable<AsyncValue<FlatPanelStatus?>> get device =>
      flatPanelProvider;

  @override
  EquipmentDeviceNotifier<FlatPanelStatus> get reader =>
      ref.read(flatPanelProvider.notifier);

  @override
  bool gone(FlatPanelStatus? s) =>
      s == null || !s.isConnected || s.deviceId != _atSend?.deviceId;

  @override
  Duration firstStall(T target) => const Duration(seconds: 3);

  // The daemon turns the light on only once the cover rests; and one failed read
  // of a moving cover reads closed. So what goes still off its target gets one
  // more look before it counts as not made.
  @override
  bool get endsWhereItStops => false;

  // FlatDeviceService.cs: MaxSettlePolls x SettlePollInterval, 40 s.
  @override
  Duration backstop(T target) => const Duration(seconds: 40);

  // A cover takes half a minute and its window closes in between.
  @override
  bool get pausesWithoutListeners => false;
}

/// The cover: open (true) or closed.
class FlatCoverCommandNotifier extends _FlatPanelCommandNotifier<bool> {
  @override
  Future<bool> send(bool target) => _apply(openCover: target);

  @override
  bool moving(FlatPanelStatus s) => s.isMoving;

  /// A faulted cover reads closed, wherever it is. A fault of the light reads
  /// the same; one that was there with the cover open is the light's.
  bool _jammed(FlatPanelStatus s) {
    final before = _atSend;
    final light =
        before != null && before.runtimeState == 'error' && before.coverOpen;
    return s.runtimeState == 'error' && !s.coverOpen && !light;
  }

  /// A fast cover can travel between two reads: it reads as asked then, and did
  /// not before, or was jammed.
  @override
  bool motionSeen(FlatPanelStatus s, bool target) {
    if (s.isMoving) return true;
    final before = _atSend;
    return before != null &&
        !_jammed(s) &&
        !s.coverStopped &&
        s.coverOpen == target &&
        (before.coverOpen != target || before.coverStopped || _jammed(before));
  }

  @override
  bool landed(FlatPanelStatus s, bool target, {required bool motionSeen}) =>
      motionSeen &&
      !s.isMoving &&
      !s.coverStopped &&
      s.coverOpen == target &&
      !_jammed(s);
}

/// The light on or off, or on at a brightness (0 is off).
typedef FlatLight = ({bool? on, int? brightness});

/// The light and its brightness.
class FlatLightCommandNotifier extends _FlatPanelCommandNotifier<FlatLight> {
  /// Whether [t] leaves the light on; a brightness alone says so too, as the
  /// daemon takes it.
  static bool turnsOn(FlatLight t) => t.on ?? (t.brightness ?? 0) > 0;

  @override
  Future<bool> send(FlatLight target) =>
      _apply(lightOn: target.on, brightness: target.brightness);

  // Held back by a moving cover, then warming up: still on its way.
  @override
  bool moving(FlatPanelStatus s) => s.isMoving || s.lightWarming;

  /// The light has no motion to wait for: it is there as soon as it reads so.
  @override
  bool landed(FlatPanelStatus s, FlatLight target, {required bool motionSeen}) {
    final on = turnsOn(target);
    return !moving(s) &&
        s.lightOn == on &&
        (!on || target.brightness == null || s.brightness == target.brightness);
  }

  // A light comes on at once, so its switch follows within the half second.
  @override
  Duration get reconcileEvery => const Duration(milliseconds: 500);
}

final flatCoverCommandProvider =
    NotifierProvider<FlatCoverCommandNotifier, DeviceCommand<bool>>(
      FlatCoverCommandNotifier.new,
    );

final flatLightCommandProvider =
    NotifierProvider<FlatLightCommandNotifier, DeviceCommand<FlatLight>>(
      FlatLightCommandNotifier.new,
    );

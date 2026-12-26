import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../models/flat_panel_status.dart';
import 'device_command_state.dart';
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
  Future<void> refresh() => ref.read(flatPanelProvider.notifier).refresh();

  @override
  bool gone(FlatPanelStatus? s) =>
      s == null || !s.isConnected || s.deviceId != _atSend?.deviceId;

  @override
  Duration firstStall(T target) => const Duration(seconds: 3);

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

  /// A fast cover can travel between two reads: it reads different then.
  @override
  bool motionSeen(FlatPanelStatus s, bool target) =>
      s.isMoving || s.coverOpen != _atSend?.coverOpen;

  @override
  bool landed(FlatPanelStatus s, bool target, {required bool motionSeen}) =>
      motionSeen && !s.isMoving && s.coverOpen == target;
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

  // The daemon turns the light on only once the cover rests.
  @override
  bool get endsWhereItStops => false;

  /// The light has no motion to wait for: it is there as soon as it reads so.
  @override
  bool landed(
    FlatPanelStatus s,
    FlatLight target, {
    required bool motionSeen,
  }) {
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

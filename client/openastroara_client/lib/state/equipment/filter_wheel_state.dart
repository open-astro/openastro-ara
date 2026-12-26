import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/filter_wheel_status.dart';
import '../settings/equipment_connection_state.dart';
import '../../models/server.dart';
import '../../models/ws_event.dart';
import '../../models/ws_event_types.dart';
import '../../services/equipment_device_api.dart';
import '../saved_server_state.dart';
import 'equipment_device_state.dart';

/// Builds an [EquipmentDeviceClient] for the FilterWheel on a server. Overridable
/// in tests so a pure fake can be injected.
final filterWheelApiFactoryProvider =
    Provider<EquipmentDeviceClient<FilterWheelStatus> Function(AraServer)>(
      (ref) =>
          (server) => EquipmentDeviceApi<FilterWheelStatus>(
            server,
            path: 'filterwheel',
            fromJson: FilterWheelStatus.fromJson,
          ),
    );

/// FilterWheel client bound to the **active** server, or `null` when none saved.
final filterWheelApiProvider =
    Provider<EquipmentDeviceClient<FilterWheelStatus>?>((ref) {
      final server = ref.watch(activeServerProvider);
      if (server == null) return null;
      final api = ref.watch(filterWheelApiFactoryProvider)(server);
      ref.onDispose(api.close);
      return api;
    });

/// Live filter-wheel status for the active server (or `null` when none is
/// connected), plus a [changeFilter] control. Connect/disconnect + the
/// liveness/busy poll come from the generic core.
class FilterWheelNotifier extends EquipmentDeviceNotifier<FilterWheelStatus> {
  @override
  EquipmentDeviceType get deviceType => EquipmentDeviceType.filterWheel;

  @override
  EquipmentDeviceClient<FilterWheelStatus>? watchClient() =>
      ref.watch(filterWheelApiProvider);

  @override
  EquipmentDeviceClient<FilterWheelStatus>? readClient() =>
      ref.read(filterWheelApiProvider);

  /// #1298 — a hand swap asked for or over moves no other state of the wheel.
  @override
  bool isPush(WsEvent event) =>
      event.type == WsEventTypes.filterWheelManualSwap || super.isPush(event);

  @override
  void onRead() => ref.read(filterWheelReadsProvider.notifier).count();

  /// Select the filter at [position]. 202-accepted; the device reports `moving`
  /// and the busy poll tracks it to the new slot.
  Future<bool> changeFilter(int position) =>
      performAction((api) => api.command('change', {'position': position}));

  /// #1298 — manual filter wheel: report the filter now in the train. Completes
  /// a pending hand swap to [position] (a run waiting on it continues).
  Future<bool> reportInstalled(int position) =>
      performAction((api) => api.command('installed', {'position': position}));

  /// #1298 — manual filter wheel: drop a standing hand-swap prompt. A run
  /// waiting on it fails that step (its retries apply).
  Future<bool> cancelManualSwap() =>
      performAction((api) => api.command('swap/cancel'));
}

/// How often the rig answered a read of the wheel. [filterWheelProvider] tells
/// nobody of a read that says the same as the last; who heard a swap event in
/// between listens here, because that read has the last word.
class FilterWheelReads extends Notifier<int> {
  @override
  int build() => 0;
  void count() => state++;
}

final filterWheelReadsProvider = NotifierProvider<FilterWheelReads, int>(
  FilterWheelReads.new,
);

final filterWheelProvider =
    AsyncNotifierProvider<FilterWheelNotifier, FilterWheelStatus?>(
      FilterWheelNotifier.new,
    );

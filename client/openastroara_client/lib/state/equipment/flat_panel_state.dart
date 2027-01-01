import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/flat_panel_status.dart';
import '../settings/equipment_connection_state.dart';
import '../../models/server.dart';
import '../../services/equipment_device_api.dart';
import '../saved_server_state.dart';
import 'equipment_device_state.dart';

/// Builds an [EquipmentDeviceClient] for the flat (cover/calibrator) panel on a
/// server. Overridable in tests so a pure fake can be injected.
final flatPanelApiFactoryProvider =
    Provider<EquipmentDeviceClient<FlatPanelStatus> Function(AraServer)>(
      (ref) =>
          (server) => EquipmentDeviceApi<FlatPanelStatus>(
            server,
            path: 'flatdevice',
            fromJson: FlatPanelStatus.fromJson,
          ),
    );

/// Flat-panel client bound to the **active** server, or `null` when none is saved.
final flatPanelApiProvider = Provider<EquipmentDeviceClient<FlatPanelStatus>?>((
  ref,
) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(flatPanelApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// Live flat-panel status for the active server (or `null` when none is
/// connected), plus the cover/light [apply] control. Connect/disconnect + the
/// liveness/busy poll come from the generic core.
class FlatPanelNotifier extends EquipmentDeviceNotifier<FlatPanelStatus> {
  @override
  EquipmentDeviceType get deviceType => EquipmentDeviceType.flatPanel;

  @override
  EquipmentDeviceClient<FlatPanelStatus>? watchClient() =>
      ref.watch(flatPanelApiProvider);

  @override
  EquipmentDeviceClient<FlatPanelStatus>? readClient() =>
      ref.read(flatPanelApiProvider);

  /// Drive the cover and/or the calibrator light (`POST .../flatdevice/apply`).
  /// Every field is optional and only the ones passed are changed, matching the
  /// daemon's `FlatPanelRequestDto`. 202-accepted; the re-read reflects the new
  /// state (the cover takes seconds to move, so it lands via the poll).
  ///
  /// [brightness] alone re-levels the light (0 turns it off); [lightOn] `true`
  /// with a brightness turns on at that level.
  Future<bool> apply({bool? openCover, bool? lightOn, int? brightness}) =>
      performAction(
        (api) => api.command('apply', {
          'open_cover': ?openCover,
          'light_on': ?lightOn,
          'brightness': ?brightness,
        }),
      );

  /// #2500 — stop the cover where it is now, even with another command still in
  /// flight. False only with no active server; a failure throws.
  Future<bool> haltCover() async {
    final api = readClient();
    if (api == null) return false;
    await api.command('halt');
    return true;
  }
}

final flatPanelProvider =
    AsyncNotifierProvider<FlatPanelNotifier, FlatPanelStatus?>(
      FlatPanelNotifier.new,
    );

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/server.dart';
import '../../services/equipment_discovery_api.dart';
import '../settings/rig_setup_state.dart';
import '../wizard_state.dart';

/// Injectable factory for the daemon discovery API — tests swap a fake so the
/// §68.2 Next-gate (and the Switch card's discovery fallback) can be exercised
/// without a live daemon. Lived in the wizard's discovery screen until the
/// Switch state layer needed it too; that screen re-exports it.
final equipmentDiscoveryApiFactoryProvider =
    Provider<EquipmentDiscoveryApi Function(AraServer)>(
      (ref) =>
          (server) =>
              EquipmentDiscoveryApi(server, bridge: typedBridgeAddress(ref)),
    );

/// The AlpacaBridge address in the setup wizard, which the profile gets on
/// Save; null outside the wizard and while it is no usable address.
String? typedBridgeAddress(Ref ref) {
  final typed = ref.read(wizardControllerProvider).draft.alpacaBridgeAddress;
  return bridgeAddressAllowed(typed) ? typed : null;
}

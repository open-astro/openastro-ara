import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/server.dart';
import 'box_state.dart' show newRigInfoProvider;
import 'equipment/rotator_state.dart';
import 'saved_server_state.dart';
import 'ws/ws_providers.dart' show serverLinkUpProvider;

/// Whether the plans of a rig wait for the camera to be turned. An older rig
/// does not say so, and images at any angle. No answer is not a "no": Riverpod
/// asks again, with longer waits each time. Also asked again when the link
/// comes back: the rig may have been updated.
final _rigWaitsForTurnsProvider = FutureProvider.autoDispose
    .family<bool, AraServer>((ref, rig) async {
      ref.listen(serverLinkUpProvider, (was, up) {
        // As a reload: that also starts the count of the retries again.
        if (was == false && up) ref.invalidateSelf(asReload: true);
      });
      return (await ref.watch(newRigInfoProvider)(rig)).cameraTurns;
    });

/// Whether a plan waits for a person to turn the camera to its framing angles
/// (#2344): no rotator is connected, and the rig is new enough to ask, both by
/// its own word. False while that is not known, and with no rig to ask.
final turnsByHandProvider = Provider.autoDispose<bool>((ref) {
  final rig = ref.watch(activeServerProvider);
  if (rig == null) return false;
  final waits = ref.watch(_rigWaitsForTurnsProvider(rig)).value ?? false;
  final rotator = ref.watch(rotatorProvider);
  return waits && rotator.hasValue && !(rotator.value?.isConnected ?? false);
});

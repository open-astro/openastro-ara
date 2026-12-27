import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'equipment/rotator_state.dart';

/// Whether a plan's framing angles are set by hand (#2344): no rotator is
/// connected, by the rig's own word. False while that is not known.
final turnsByHandProvider = Provider<bool>((ref) {
  final rotator = ref.watch(rotatorProvider);
  return rotator.hasValue && !(rotator.value?.isConnected ?? false);
});

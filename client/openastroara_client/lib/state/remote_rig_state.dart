import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/remote_rig_service.dart';

/// Where the remembered Tailscale names are kept; overridden in tests.
final remoteRigServiceProvider = Provider<RemoteRigService>((ref) => RemoteRigService());

/// The rigs remembered by their Tailscale name (#2552), in the order saved.
class RemoteRigsNotifier extends AsyncNotifier<List<RemoteRig>> {
  @override
  Future<List<RemoteRig>> build() => ref.read(remoteRigServiceProvider).load();

  /// Saves [rig], in place of what its name stood for before.
  Future<void> remember(RemoteRig rig) => _change((rigs) => [...rigs.where((r) => !r.isAt(rig.host)), rig]);

  Future<void> forget(RemoteRig rig) => _change((rigs) => [...rigs.where((r) => !r.isAt(rig.host))]);

  Future<void> _change(List<RemoteRig> Function(List<RemoteRig>) change) async {
    final rigs = change(await future);
    state = AsyncData(rigs);
    await ref.read(remoteRigServiceProvider).save(rigs);
  }
}

final remoteRigsProvider = AsyncNotifierProvider<RemoteRigsNotifier, List<RemoteRig>>(RemoteRigsNotifier.new);

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/remote_rig_service.dart';

/// Where the remembered Tailscale names are kept; overridden in tests.
final remoteRigServiceProvider = Provider<RemoteRigService>((ref) => RemoteRigService());

/// The rigs remembered by their Tailscale name (#2552), in the order saved.
class RemoteRigsNotifier extends AsyncNotifier<List<RemoteRig>> {
  /// The last write; the next one waits for it.
  Future<void> _saving = Future.value();

  @override
  Future<List<RemoteRig>> build() => ref.read(remoteRigServiceProvider).load();

  /// Saves [rig], in place of what its name stood for before.
  Future<void> remember(RemoteRig rig) => _change((rigs) => [...rigs.where((r) => !r.isAt(rig.host)), rig]);

  Future<void> forget(RemoteRig rig) => _change((rigs) => [...rigs.where((r) => !r.isAt(rig.host))]);

  Future<void> _change(List<RemoteRig> Function(List<RemoteRig>) change) async {
    await future;
    // Read after the wait: another change may have come first.
    final rigs = change(state.requireValue);
    state = AsyncData(rigs);
    final service = ref.read(remoteRigServiceProvider);
    await (_saving = _saving.then((_) => service.save(rigs)));
  }
}

final remoteRigsProvider = AsyncNotifierProvider<RemoteRigsNotifier, List<RemoteRig>>(RemoteRigsNotifier.new);

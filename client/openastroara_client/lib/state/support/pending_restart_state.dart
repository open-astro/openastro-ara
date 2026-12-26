import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/ws_event_types.dart';
import '../../services/server_maintenance_api.dart';
import '../ws/ws_providers.dart';

/// Whether a restart of Ara Server waits for the rig to be idle (#1951),
/// whichever device asked for it. False when no rig is saved.
class PendingRestartNotifier extends AsyncNotifier<bool> {
  /// Counts what was heard, so a slower read or answer does not undo it.
  var _heard = 0;

  /// What was heard last.
  var _waits = false;

  @override
  Future<bool> build() async {
    final api = ref.watch(serverMaintenanceApiProvider);
    ref.listen(wsEventsProvider, (_, next) {
      switch (next.asData?.value.type) {
        case WsEventTypes.serverRestartPending:
          _hear(true);
        case WsEventTypes.serverRestartCancelled ||
            WsEventTypes.serverRestartImminent:
          _hear(false);
      }
    });
    ref.listen(serverLinkUpProvider, (_, up) {
      if (up) ref.invalidateSelf();
    });
    // Out of sight it is told the last event only, whatever that was about.
    ref.onResume(() {
      // Not inside the callback: Riverpod forbids it.
      scheduleMicrotask(() {
        if (ref.mounted) ref.invalidateSelf();
      });
    });
    if (api == null) return false;
    final heard = _heard;
    try {
      final waits = await api.restartWaits();
      return heard == _heard ? waits : _waits;
    } catch (_) {
      if (heard == _heard) rethrow;
      return _waits;
    }
  }

  void _hear(bool waits) {
    _heard++;
    _waits = waits;
    state = AsyncData(waits);
  }

  /// Restarts the rig's server once nothing runs. True when that has to wait,
  /// false when it restarts at once.
  Future<bool> restartOnIdle() => _send((api) => api.restartOnIdle());

  Future<void> cancel() => _send((api) async {
    await api.cancelRestartOnIdle();
    return false;
  });

  Future<bool> _send(Future<bool> Function(ServerMaintenanceApi) call) async {
    final api = ref.read(serverMaintenanceApiProvider)!;
    final heard = _heard;
    final waits = await call(api);
    // An event that came meanwhile says more than this answer. And by now the
    // page may be closed, or show another rig.
    if (ref.mounted &&
        heard == _heard &&
        ref.read(serverMaintenanceApiProvider) == api) {
      _hear(waits);
    }
    return waits;
  }
}

final pendingRestartProvider =
    AsyncNotifierProvider.autoDispose<PendingRestartNotifier, bool>(
      PendingRestartNotifier.new,
    );

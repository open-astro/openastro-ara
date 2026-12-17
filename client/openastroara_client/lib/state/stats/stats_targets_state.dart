import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/server.dart';
import '../../models/stats/stats_target.dart';
import '../../services/stats_targets_api.dart';
import '../saved_server_state.dart';
import 'stats_refresh_mixin.dart';

/// Builds a [StatsTargetsClient] for a server. Overridable in tests.
final statsTargetsApiFactoryProvider =
    Provider<StatsTargetsClient Function(AraServer)>(
  (ref) => StatsTargetsApi.new,
);

/// [StatsTargetsClient] bound to the active server ([activeServerProvider]), or
/// `null` when no server is saved. Closes the old Dio on a server change.
final statsTargetsApiProvider = Provider<StatsTargetsClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(statsTargetsApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// The active server's imaged targets (busiest first). `null` data means no
/// server is saved. Read-only; [refresh] re-reads on demand.
class StatsTargetsNotifier extends AsyncNotifier<List<StatsTarget>?>
    with StatsRefreshMixin<List<StatsTarget>> {
  @override
  Future<List<StatsTarget>?> build() async {
    markBuild();
    final api = ref.watch(statsTargetsApiProvider);
    if (api == null) return null;
    return api.fetchTargets();
  }

  /// Re-reads the targets, keeping the previous list on screen if the read
  /// fails (the section shows a stale banner). See [StatsRefreshMixin].
  Future<void> refresh() => refreshUsing(() async {
        final api = ref.read(statsTargetsApiProvider);
        return api?.fetchTargets();
      });
}

final statsTargetsProvider =
    AsyncNotifierProvider<StatsTargetsNotifier, List<StatsTarget>?>(
        StatsTargetsNotifier.new);

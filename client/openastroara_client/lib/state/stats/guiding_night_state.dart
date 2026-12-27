import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/guiding/frame_guiding.dart';
import '../../models/server.dart';
import '../../services/guiding_night_api.dart';
import '../saved_server_state.dart';
import 'stats_refresh_mixin.dart';

/// Builds a [GuidingNightClient] for a server. Overridable in tests.
final guidingNightApiFactoryProvider =
    Provider<GuidingNightClient Function(AraServer)>(
      (ref) => GuidingNightApi.new,
    );

final guidingNightApiProvider = Provider<GuidingNightClient?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ref.watch(guidingNightApiFactoryProvider)(server);
  ref.onDispose(api.close);
  return api;
});

/// Tonight's guiding record; `null` data means no server is saved.
class GuidingNightNotifier extends AsyncNotifier<GuidingNight?>
    with StatsRefreshMixin<GuidingNight> {
  @override
  Future<GuidingNight?> build() async {
    markBuild();
    final api = ref.watch(guidingNightApiProvider);
    if (api == null) return null;
    return api.fetch();
  }

  /// Re-reads, keeping the record on screen if the read fails.
  Future<void> refresh() => refreshUsing(() async {
    final api = ref.read(guidingNightApiProvider);
    return api?.fetch();
  });
}

final guidingNightProvider =
    AsyncNotifierProvider<GuidingNightNotifier, GuidingNight?>(
      GuidingNightNotifier.new,
    );

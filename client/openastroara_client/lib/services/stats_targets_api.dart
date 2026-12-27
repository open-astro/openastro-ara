import 'package:dio/dio.dart';

import '../models/server.dart';
import '../models/stats/stats_target.dart';

/// The per-target rollups the state layer depends on. An interface so tests can
/// supply a pure fake (no Dio); [StatsTargetsApi] is the Dio-backed one.
abstract interface class StatsTargetsClient {
  /// Targets the catalog has frames for, busiest first. Throws on a transport
  /// error or a non-object body (wire contract drift).
  Future<List<StatsTarget>> fetchTargets();

  void close();
}

/// Dio wrapper over `/api/v1/stats/targets`.
class StatsTargetsApi implements StatsTargetsClient {
  final Dio _dio;

  /// [dio] is injectable so tests can supply a mock `HttpClientAdapter`;
  /// production passes nothing and a server-bound Dio is built.
  StatsTargetsApi(AraServer server, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 10),
            ));

  @override
  Future<List<StatsTarget>> fetchTargets() async {
    final res = await _dio.get<dynamic>('/api/v1/stats/targets');
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException('stats/targets returned a non-object body (${data.runtimeType})');
    }
    final list = data['targets'];
    if (list is! List) {
      throw const FormatException('stats/targets body has no targets array');
    }
    return list
        .whereType<Map<String, dynamic>>()
        .map(StatsTarget.fromJson)
        // A row with no name belongs to no target.
        .where((t) => t.targetName.isNotEmpty)
        .toList(growable: false);
  }

  @override
  void close() => _dio.close(force: true);
}

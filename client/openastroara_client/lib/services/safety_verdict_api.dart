import 'package:dio/dio.dart';

import '../models/safety_monitor_status.dart';
import '../models/safety_verdict.dart';
import '../models/server.dart';

/// Reads what the rig says of the safety of the conditions. An interface so
/// tests can supply a pure fake.
abstract interface class SafetyVerdictClient {
  /// Null when an older rig can't say: it has no verdict, and its safety
  /// monitor alone can't tell that the weather limits hold.
  Future<SafetyVerdict?> read();

  void close();
}

/// `GET /api/v1/safety/verdict`; on a daemon without it the safety monitor.
class SafetyVerdictApi implements SafetyVerdictClient {
  final Dio _dio;

  SafetyVerdictApi(AraServer server)
    : _dio = Dio(
        BaseOptions(
          baseUrl: server.baseUrl,
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );

  @override
  Future<SafetyVerdict?> read() async {
    if (await _get('/api/v1/safety/verdict') case final json?) {
      return SafetyVerdict.fromJson(json);
    }
    final json = await _get('/api/v1/equipment/safetymonitor');
    if (json == null) return null;
    final monitor = SafetyMonitorStatus.fromJson(json);
    return monitor.isConnected && !monitor.safe
        ? const SafetyVerdict(
            SafetyVerdictState.unsafe,
            reasons: ['safety monitor reports unsafe'],
          )
        : null;
  }

  /// Null on a 404. Every other answer that is no JSON object throws.
  Future<Map<String, dynamic>?> _get(String path) async {
    try {
      return (await _dio.get<dynamic>(path)).data as Map<String, dynamic>;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  @override
  void close() => _dio.close(force: true);
}

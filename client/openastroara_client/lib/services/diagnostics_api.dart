import 'package:dio/dio.dart';

import '../models/server.dart';

/// Reads the rig's open §51 diagnostics.
class DiagnosticsApi {
  final Dio _dio;

  DiagnosticsApi(AraServer server)
    : _dio = Dio(
        BaseOptions(
          baseUrl: server.baseUrl,
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );

  /// The issues that are open now, as `GET /api/v1/diagnostics/state` has them.
  Future<List<dynamic>> openIssues() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/diagnostics/state',
    );
    return res.data!['open_issues'] as List<dynamic>;
  }

  void close() => _dio.close(force: true);
}

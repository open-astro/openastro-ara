import 'package:dio/dio.dart';

import '../models/guiding/frame_guiding.dart';
import '../models/server.dart';

/// Tonight's guiding record (`GET /api/v1/stats/guiding-night`): what "Ara
/// tunes guiding" changed and the frames that stood out. An interface so tests
/// can hand in a fake.
abstract interface class GuidingNightClient {
  Future<GuidingNight> fetch();
  void close();
}

class GuidingNightApi implements GuidingNightClient {
  final Dio _dio;

  GuidingNightApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  @override
  Future<GuidingNight> fetch() async {
    final res = await _dio.get<dynamic>('/api/v1/stats/guiding-night');
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw FormatException(
        'stats/guiding-night returned a non-object body (${data.runtimeType})',
      );
    }
    return GuidingNight.fromJson(data);
  }

  @override
  void close() => _dio.close(force: true);
}

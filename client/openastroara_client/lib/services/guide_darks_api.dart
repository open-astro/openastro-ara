import 'package:dio/dio.dart';

import '../models/guide_darks.dart';
import '../models/server.dart';

/// Guide darks. An interface so the screens can be tested with a fake.
abstract interface class GuideDarksClient {
  Future<GuideDarks> get();

  /// Start a build of [choice], or of what Ara guides with: Ara closes a cover
  /// it can close, else waits for the cap.
  Future<GuideDarks> build([GuideDarksChoice? choice]);

  /// The cap is on the guide scope: the build goes on.
  Future<GuideDarks> continueBuild();
  Future<void> stop();
  void close();
}

/// Dio-backed client for `/api/v1/equipment/guider/guide-darks*`.
class GuideDarksApi implements GuideDarksClient {
  final Dio _dio;
  GuideDarksApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  static const _base = '/api/v1/equipment/guider/guide-darks';

  static GuideDarks _parse(dynamic data) => data is Map<String, dynamic>
      ? GuideDarks.fromJson(data)
      : GuideDarks.empty;

  @override
  Future<GuideDarks> get() async =>
      _parse((await _dio.get<dynamic>(_base)).data);

  @override
  Future<GuideDarks> build([GuideDarksChoice? choice]) async => _parse(
    (await _dio.post<dynamic>('$_base/build', data: choice?.toJson())).data,
  );

  @override
  Future<GuideDarks> continueBuild() async =>
      _parse((await _dio.post<dynamic>('$_base/continue')).data);

  @override
  Future<void> stop() async => _dio.post<dynamic>('$_base/stop');

  @override
  void close() => _dio.close(force: true);
}

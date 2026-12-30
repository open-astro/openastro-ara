import 'package:dio/dio.dart';

import '../models/guide_darks.dart';
import '../models/server.dart';

/// The rig's daemon is from before guide darks: only the guider's own dark
/// library build is there.
class GuideDarksUnsupported implements Exception {
  const GuideDarksUnsupported();
}

/// Guide darks. An interface so the screens can be tested with a fake.
/// Every call throws [GuideDarksUnsupported] on a daemon without them.
abstract interface class GuideDarksClient {
  Future<GuideDarks> get();

  /// Start a build of [choice], or of what Ara guides with: Ara closes a cover
  /// it can close, else waits for the cap.
  Future<GuideDarks> build([GuideDarksChoice? choice]);

  /// The cap is on the guide scope: the build goes on.
  Future<GuideDarks> continueBuild();
  Future<void> stop();

  /// The person took the cap off the guide scope (#2438).
  Future<void> capIsOff();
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

  static Future<dynamic> _data(Future<Response<dynamic>> call) async {
    try {
      return (await call).data;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) throw const GuideDarksUnsupported();
      rethrow;
    }
  }

  @override
  Future<GuideDarks> get() async =>
      _parse(await _data(_dio.get<dynamic>(_base)));

  @override
  Future<GuideDarks> build([GuideDarksChoice? choice]) async => _parse(
    await _data(_dio.post<dynamic>('$_base/build', data: choice?.toJson())),
  );

  @override
  Future<GuideDarks> continueBuild() async =>
      _parse(await _data(_dio.post<dynamic>('$_base/continue')));

  @override
  Future<void> stop() => _data(_dio.post<dynamic>('$_base/stop'));

  @override
  Future<void> capIsOff() => _data(_dio.post<dynamic>('$_base/cap-off'));

  @override
  void close() => _dio.close(force: true);
}

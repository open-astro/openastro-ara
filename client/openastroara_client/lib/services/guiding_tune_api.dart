import 'package:dio/dio.dart';

import '../models/guiding_tune.dart';
import '../models/server.dart';

/// The Checklist's Guiding step. An interface so the card can be tested with a fake.
abstract interface class GuidingTuneClient {
  Future<GuidingTune> get();

  /// [assistant]: `auto` (runs when this guide rig has none yet), `always`
  /// (Run assistant) or `skip` (Calibrate again). Only after the person
  /// pressed "Move the mount": the daemon refuses a start without it.
  Future<GuidingTune> start({required String assistant});
  Future<void> stop();

  /// Put back the guider settings the last run replaced.
  Future<GuidingTune> undo();
  void close();
}

/// Dio-backed client for `/api/v1/equipment/guider/tuning*`.
class GuidingTuneApi implements GuidingTuneClient {
  final Dio _dio;
  GuidingTuneApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  static const _base = '/api/v1/equipment/guider/tuning';

  static GuidingTune _parse(dynamic data) => data is Map<String, dynamic>
      ? GuidingTune.fromJson(data)
      : GuidingTune.empty;

  @override
  Future<GuidingTune> get() async =>
      _parse((await _dio.get<dynamic>(_base)).data);

  @override
  Future<GuidingTune> start({required String assistant}) async => _parse(
    (await _dio.post<dynamic>(
      '$_base/start',
      data: {'move_confirmed': true, 'assistant': assistant},
    )).data,
  );

  @override
  Future<void> stop() async => _dio.post<dynamic>('$_base/stop');

  @override
  Future<GuidingTune> undo() async =>
      _parse((await _dio.post<dynamic>('$_base/undo')).data);

  @override
  void close() => _dio.close(force: true);
}

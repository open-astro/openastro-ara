import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/end_night.dart';
import '../models/server.dart';
import '../state/saved_server_state.dart';
import 'refusal.dart';

/// The rig's End Night routes (#1901).
class EndNightApi {
  EndNightApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  final Dio _dio;

  static const _path = '/api/v1/end-night';

  /// A rig from before End Night answers 404: the same as one that cannot say
  /// what it can do ([EndNightStatus.hostActions] null).
  Future<EndNightStatus> status() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('$_path/status');
      return EndNightStatus.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return const EndNightStatus();
      rethrow;
    }
  }

  /// Always names the mount choice: a start without it moves the mount.
  /// Throws a [Refusal] when the rig says no.
  Future<EndNightStatus> start({
    required ShutdownMount mount,
    required ShutdownThen then,
  }) => _send(_path, {
    'mount': mount.name,
    ...switch (then) {
      ShutdownThen.shutDown => const {},
      ShutdownThen.restart => const {'restart_host': true},
      ShutdownThen.keepOn => const {'shut_down_host': false},
    },
  });

  Future<EndNightStatus> cancel() => _send('$_path/cancel', null);

  Future<EndNightStatus> _send(String path, Object? body) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(path, data: body);
      return EndNightStatus.fromJson(res.data ?? const {});
    } on DioException catch (e) {
      throw Refusal.fromDio(e) ?? e;
    }
  }

  void close() => _dio.close(force: true);
}

/// Null when no rig is saved.
final endNightApiProvider = Provider<EndNightApi?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = EndNightApi(server);
  ref.onDispose(api.close);
  return api;
});

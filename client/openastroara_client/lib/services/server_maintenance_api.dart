import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/server.dart';
import '../state/saved_server_state.dart';

/// Daemon build + platform identity from `GET /api/v1/server/versions` — what
/// the operator needs when reporting a problem or checking an update landed.
class DaemonVersions {
  const DaemonVersions({
    required this.daemonVersion,
    required this.daemonGitSha,
    required this.dotnetVersion,
    required this.osRelease,
    required this.osArch,
    this.boardModel,
    this.guiderVersion,
    this.alpacaServers = const [],
    this.astapVersion,
  });

  final String daemonVersion;
  final String daemonGitSha;
  final String dotnetVersion;
  final String osRelease;
  final String osArch;

  /// The rest of the rig's versions; null or empty from an older daemon or
  /// when the rig couldn't read them.
  final String? boardModel;
  final String? guiderVersion;
  final List<AlpacaServerVersion> alpacaServers;
  final String? astapVersion;

  factory DaemonVersions.fromJson(Map<String, dynamic> json) => DaemonVersions(
    daemonVersion: json['daemon_version'] as String? ?? 'unknown',
    daemonGitSha: json['daemon_git_sha'] as String? ?? '',
    dotnetVersion: json['dotnet_version'] as String? ?? '',
    osRelease: json['os_release'] as String? ?? '',
    osArch: json['os_arch'] as String? ?? '',
    boardModel: json['board_model'] as String?,
    guiderVersion: json['guider_version'] as String?,
    alpacaServers: [
      for (final s in json['alpaca_servers'] as List? ?? const [])
        if (s is Map<String, dynamic>) AlpacaServerVersion.fromJson(s),
    ],
    astapVersion: json['astap_version'] as String?,
  );
}

/// One Alpaca server the rig's devices are on (AlpacaBridge), from its
/// management description; name, maker and version null when it didn't answer.
class AlpacaServerVersion {
  const AlpacaServerVersion({
    required this.host,
    required this.port,
    this.serverName,
    this.manufacturer,
    this.version,
  });

  final String host;
  final int port;
  final String? serverName;
  final String? manufacturer;
  final String? version;

  /// AlpacaBridge for OpenAstro's own server (its ServerName is the generic
  /// "AlpacaHTTP"), else what the server calls itself.
  String get label => manufacturer == 'OpenAstro.net'
      ? 'AlpacaBridge'
      : (serverName?.isNotEmpty ?? false)
      ? serverName!
      : 'Alpaca server';

  factory AlpacaServerVersion.fromJson(Map<String, dynamic> json) =>
      AlpacaServerVersion(
        host: json['host'] as String? ?? '',
        port: (json['port'] as num?)?.toInt() ?? 0,
        serverName: json['server_name'] as String?,
        manufacturer: json['manufacturer'] as String?,
        version: json['version'] as String?,
      );
}

/// §33/§34 — daemon identity and the two restart verbs. Restarting is the
/// in-app answer to "the daemon is wedged" that otherwise costs an SSH session.
class ServerMaintenanceApi {
  ServerMaintenanceApi(AraServer server, {Dio? dio})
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

  Future<DaemonVersions> versions() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/server/versions');
    final data = res.data;
    if (data is! Map<String, dynamic>) {
      throw const FormatException('server/versions returned a non-object body');
    }
    return DaemonVersions.fromJson(data);
  }

  /// Restart now — in-flight work is lost; the caller confirms first.
  Future<void> restart({String reason = 'operator_requested'}) =>
      _dio.post<Map<String, dynamic>>(
        '/api/v1/server/restart',
        queryParameters: {'reason': reason},
      );

  static const _onIdle = '/api/v1/server/restart-on-idle';

  /// Restart when nothing is running — safe to fire mid-evening. True when it
  /// waits, false when the rig restarts at once; a rig from before it said
  /// which (#1951) may do either, and counts as waiting.
  Future<bool> restartOnIdle({String reason = 'operator_requested'}) async {
    final res = await _dio.post<Map<String, dynamic>>(
      _onIdle,
      queryParameters: {'reason': reason},
    );
    return res.data?['status'] != 'restarting';
  }

  /// Takes back a restart that waits; with none waiting it does nothing.
  Future<void> cancelRestartOnIdle() => _dio.delete<void>(_onIdle);

  /// Whether a restart waits for the rig to be idle, whoever asked for it.
  Future<bool> restartWaits() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/server/state');
    return res.data?['pending_restart'] != null;
  }

  void close() => _dio.close(force: true);
}

/// Null when no rig is saved.
final serverMaintenanceApiProvider = Provider<ServerMaintenanceApi?>((ref) {
  final server = ref.watch(activeServerProvider);
  if (server == null) return null;
  final api = ServerMaintenanceApi(server);
  ref.onDispose(api.close);
  return api;
});

final daemonVersionsProvider = FutureProvider.autoDispose<DaemonVersions?>((
  ref,
) async {
  final server = ref.watch(activeServerProvider);
  if (server == null) {
    return null;
  }
  final api = ServerMaintenanceApi(server);
  ref.onDispose(api.close);
  return api.versions();
});

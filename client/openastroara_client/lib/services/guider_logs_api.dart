import 'package:dio/dio.dart';

import '../models/server.dart';

/// One guide log on the rig, as `GET /api/v1/equipment/guider/logs` lists it.
class GuiderLogFile {
  const GuiderLogFile({
    required this.name,
    required this.sizeBytes,
    required this.modifiedUtc,
  });

  /// `PHD2_GuideLog_2026-12-24_190412.txt`, and the key to read it with.
  final String name;
  final int sizeBytes;

  /// When the guider last wrote to it.
  final DateTime modifiedUtc;

  static final _stamp = RegExp(
    r'_(\d{4})-(\d{2})-(\d{2})_(\d{2})(\d{2})(\d{2})\.txt$',
  );

  /// When the guider started this log: the rig's own clock, with no zone, as
  /// the times in the log are. Null for a name without a time in it.
  DateTime? get startedAt {
    final m = _stamp.firstMatch(name);
    if (m == null) return null;
    final [y, mo, d, h, mi, s] = [
      for (var i = 1; i <= 6; i++) int.parse(m[i]!),
    ];
    return DateTime(y, mo, d, h, mi, s);
  }

  static GuiderLogFile? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final modified = DateTime.tryParse('${json['modified_utc']}');
    if (name is! String || modified == null) return null;
    final size = json['size_bytes'];
    return GuiderLogFile(
      name: name,
      sizeBytes: size is num ? size.toInt() : int.tryParse('$size') ?? 0,
      modifiedUtc: modified.toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is GuiderLogFile &&
      other.name == name &&
      other.sizeBytes == sizeBytes &&
      other.modifiedUtc == modifiedUtc;

  @override
  int get hashCode => Object.hash(name, sizeBytes, modifiedUtc);
}

/// The rig has guide logs, or may have, but Ara may not read them there.
class GuideLogsUnreadable implements Exception {
  const GuideLogsUnreadable();
}

/// #1874 — the guider's guide logs. An interface, for a fake in tests.
abstract interface class GuiderLogsClient {
  /// The one written to last first.
  Future<List<GuiderLogFile>> list();

  /// The text of the log [name] as it is now.
  Future<String> read(String name);
  void close();
}

/// Dio-backed [GuiderLogsClient]. The rig packs a log with gzip, which Dart's
/// HTTP client asks for and unpacks by itself.
class GuiderLogsApi implements GuiderLogsClient {
  GuiderLogsApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              // A night's log is a few MB, over the rig's own Wi-Fi.
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final Dio _dio;

  static const _path = '/api/v1/equipment/guider/logs';
  static const _unreadable =
      'https://openastro.net/errors/guide-logs-unreadable';

  @override
  Future<List<GuiderLogFile>> list() => _ask(() async {
    final data = (await _dio.get<dynamic>(_path)).data;
    return [
      if (data is List)
        for (final f in data) ?GuiderLogFile.fromJson(f),
    ];
  });

  @override
  Future<String> read(String name) => _ask(() async {
    final res = await _dio.get<String>(
      '$_path/${Uri.encodeComponent(name)}',
      options: Options(responseType: ResponseType.plain),
    );
    return res.data ?? '';
  });

  static Future<T> _ask<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on DioException catch (e) {
      // The problem comes as a map or, asked for as text, as its text.
      if ('${e.response?.data}'.contains(_unreadable)) {
        throw const GuideLogsUnreadable();
      }
      rethrow;
    }
  }

  @override
  void close() => _dio.close(force: true);
}

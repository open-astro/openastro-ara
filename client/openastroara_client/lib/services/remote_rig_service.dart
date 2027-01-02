import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Whether [host] is a full Tailscale name, `rig.tailnet.ts.net`. Such a name
/// stays with the rig on every network, unlike its address (#1129).
bool isTailscaleName(String host) =>
    RegExp(r'^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net\.?$', caseSensitive: false).hasMatch(host);

/// A rig the person asked the app to remember by its Tailscale name (#2552).
class RemoteRig {
  const RemoteRig({required this.host, required this.port, required this.name, this.uuid});

  final String host;
  final int port;
  final String name;

  /// The daemon's server_uuid when it was saved; null from a daemon that does
  /// not keep it across restarts.
  final String? uuid;

  /// The same name, however it was typed.
  bool isAt(String other) => _key(host) == _key(other);

  static String _key(String host) => host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');

  Map<String, Object> toJson() => {'host': host, 'port': port, 'name': name, 'server_uuid': ?uuid};

  static RemoteRig? fromJson(Object? json) {
    if (json is! Map) return null;
    final (host, port, name, uuid) = (json['host'], json['port'], json['name'], json['server_uuid']);
    if (host is! String || !isTailscaleName(host) || port is! int || name is! String) return null;
    return RemoteRig(host: host, port: port, name: name, uuid: uuid is String ? uuid : null);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteRig && other.host == host && other.port == port && other.name == name && other.uuid == uuid;

  @override
  int get hashCode => Object.hash(host, port, name, uuid);

  @override
  String toString() => 'RemoteRig($name at $host:$port, uuid=$uuid)';
}

/// Keeps the rigs of [RemoteRig] on this device. Tailscale names only, and only
/// those the person ticked: every other address still lasts one session (#1129).
///
/// Same small-JSON-file pattern as [LastRigService].
class RemoteRigService {
  /// [supportDir] overrides the app-support directory lookup (tests use a temp
  /// dir; production uses path_provider).
  RemoteRigService({Future<Directory> Function()? supportDir})
      : _supportDir = supportDir ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _supportDir;

  Future<File> _file() async => File('${(await _supportDir()).path}/remote_rigs.json');

  /// The saved rigs; empty when nothing is stored or on any read error.
  Future<List<RemoteRig>> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return const [];
      final decoded = jsonDecode(await f.readAsString());
      return [for (final e in decoded is List ? decoded : const []) ?RemoteRig.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  /// Beside the old list first, so a write that breaks off leaves that whole.
  Future<void> save(List<RemoteRig> rigs) async {
    try {
      final f = await _file();
      final part = File('${f.path}.part');
      await part.writeAsString(jsonEncode(rigs), flush: true);
      await part.rename(f.path);
    } catch (_) {
      /* best effort: a failed write only means the name is typed again */
    }
  }
}

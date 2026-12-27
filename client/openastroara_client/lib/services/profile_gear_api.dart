import 'package:dio/dio.dart';

import '../models/discovered_device.dart';
import '../models/server.dart';
import '../state/settings/equipment_connection_state.dart';

/// The devices a profile remembers, for editing that profile: what they are
/// (switched off ones too), and the change of one of them. Everything here
/// acts on the profile that is active on the rig.
class ProfileGearApi {
  ProfileGearApi(AraServer server, {Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: server.baseUrl,
              connectTimeout: const Duration(seconds: 3),
              receiveTimeout: const Duration(seconds: 5),
              sendTimeout: const Duration(seconds: 5),
            ),
          );

  final Dio _dio;

  /// How long a switch gets to let go before it can be removed.
  static const removeTries = 5;
  static const removeWait = Duration(milliseconds: 400);

  static String _path(EquipmentDeviceType type) =>
      '/api/v1/equipment/${DiscoveredDevice.restSegmentFor(type)}';

  /// What the active profile remembers, with that profile's id. Throws when the
  /// rig cannot say: that is not "no devices".
  Future<({String? profileId, List<DiscoveredDevice> devices})>
  remembered() async {
    final res = await _dio.get<dynamic>('/api/v1/equipment/remembered');
    final body = res.data;
    if (body is! Map<String, dynamic> || body['devices'] is! List) {
      throw const FormatException('no list of remembered devices');
    }
    return (
      profileId: body['profile_id']?.toString(),
      devices: [
        for (final d in body['devices'] as List)
          if (d is Map<String, dynamic> &&
              DiscoveredDevice.tryParseDeviceType(d['type']) != null)
            DiscoveredDevice.fromJson(d),
      ],
    );
  }

  /// Connect [device]; the profile remembers it from then on, and the one it
  /// replaces is let go (a switch joins the others).
  Future<void> connect(DiscoveredDevice device) => _dio.post<void>(
    '${_path(device.deviceType)}/connect',
    data: {'device': device.toConnectRequestJson()},
  );

  /// The profile uses no device of [type] any more.
  Future<void> forget(EquipmentDeviceType type) async {
    await _dio.delete<void>('${_path(type)}/remembered');
    if (type != EquipmentDeviceType.switchDevice) {
      await _dio.post<void>('${_path(type)}/disconnect');
    }
  }

  /// One switch leaves the profile, the others stay. A live switch cannot be
  /// removed, and letting go takes it a moment.
  Future<void> removeSwitch(String id, {required bool wasLast}) async {
    final path =
        '${_path(EquipmentDeviceType.switchDevice)}/${Uri.encodeComponent(id)}';
    await _dio.post<void>('$path/disconnect');
    for (var i = 1; ; i++) {
      try {
        await _dio.delete<void>(path);
        break;
      } on DioException catch (e) {
        final code = e.response?.statusCode;
        if (code == 409 && i < removeTries) {
          await Future<void>.delayed(removeWait);
          continue;
        }
        // The rig does not hold it (it was never on since the rig started):
        // only the memory of it is left, which goes with the last switch.
        if (code == 404 && wasLast) break;
        rethrow;
      }
    }
    if (wasLast) await forget(EquipmentDeviceType.switchDevice);
  }

  void close() => _dio.close(force: true);
}

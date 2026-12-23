import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/services/profile_gear_api.dart';

import 'fake_section_rig.dart';

/// A saved profile whose every value differs from a fresh one, with the
/// awkward ones in it: a peak QE that is no round percent, an IPv6 guider, an
/// exposure between the wizard's steps, a filter whose kind is not the guess
/// for its name, a zone that is not the site's.
Map<String, Map<String, Object?>> filledProfile() => {
  for (final MapEntry(:key, :value) in rigDefaults.entries) key: {...value},
  'storage': {...rigStorage, 'file_format': 'xisf'},
  'site': {
    ...rigDefaults['site']!,
    'site_name': 'Hill',
    'latitude_deg': 41.123456,
    'longitude_deg': -74.654321,
    'elevation_m': 312.0,
    'time_zone': 'Europe/Lisbon',
    'bortle_class': 3,
    'typical_seeing_arcsec': 1.7,
    'observer_name': 'Me',
  },
  'safety': {
    ...rigDefaults['safety']!,
    'meridian_flip_auto': false,
    'stop_before_meridian_min': 12,
  },
  'rig-setup': {
    'slew_settle_seconds': 9,
    'rotator_min_angle_deg': -170.5,
    'rotator_max_angle_deg': 170.0,
    'alpaca_bridge_address': 'bridge.lan:6801',
  },
  'optics': {
    'focal_length_mm': 571.5,
    'reducer_factor': 0.63,
    'sensor_width_px': 6248,
    'sensor_height_px': 4176,
    'pixel_size_um': 3.76,
    'aperture_mm': 81.3,
    'telescope_name': 'Refractor',
  },
  'camera-electronics': {
    'sensor_name': 'IMX571',
    'read_noise_e': 1.55,
    'full_well_e': 50000,
    'electrons_per_adu': 0.25,
    'gain': 100,
    'quantum_efficiency_peak': 0.57,
    'auto_captured': true,
  },
  'imaging-defaults': {
    'exposure_seconds': 180,
    'gain': -1,
    'offset': -1,
    'bin': 2,
    'frame_kind': 'dark',
    'cooler_target_c': -7.5,
    'cooler_ramp_c_per_min': 0.5,
    'warmup_at_session_end': true,
  },
  'filter-set': {
    'filters': [
      {'name': 'L', 'kind': 'l', 'bandwidth_nm': 0},
      {'name': 'Mystery', 'kind': 'duo', 'bandwidth_nm': 4.5},
      {'name': 'Ha', 'kind': 'osc', 'bandwidth_nm': 3},
    ],
  },
  'autofocus': {
    ...rigDefaults['autofocus']!,
    'steps': 9,
    'step_size': 133,
    'step_size_auto': false,
    'backlash_in_steps': 40,
    'backlash_out_steps': 60,
  },
  'phd2': {
    ...rigDefaults['phd2']!,
    'host': 'fd00::12',
    'port': 4500,
    'dither_main_px': 3.5,
    'settle_arcsec': 0.9,
    'settle_time_sec': 7,
    'guide_focal_length': 240,
    'guide_pixel_size': 2.9,
    'guider_camera': 'Guide cam [10.0.0.5:11111/1]',
    'guider_camera_id': 'cam-guid',
    'guider_camera_alpaca_unique_id': 'guide-uid',
    'guider_mount': 'Alpaca Mount',
    'guider_aux_mount': 'Aux',
    'guider_rotator': 'Rot',
    'guider_alpaca_host': '10.0.0.5',
    'guider_alpaca_port': 11111,
    'guide_exposure_min_ms': 1700,
    'guide_exposure_max_ms': 5300,
    'dec_minimum_move': 0.2,
    'phd2_profile_id': 3,
  },
  'cooling-fan': {'device_id': 'power', 'port_id': 2},
};

Map<String, Object?> gearJson(
  String type,
  String id, {
  String? name,
  int number = 0,
  String ip = '10.0.0.5',
}) => {
  'unique_id': id,
  'name': name ?? id,
  'type': type,
  'host_name': 'bridge',
  'ip_address': ip,
  'ip_port': 11111,
  'alpaca_device_number': number,
  'use_https': false,
};

/// A rig that holds one profile store ([FakeSectionRig]) with everything an
/// edit asks besides: the profile list, a rename, the remembered devices.
/// Every write is in [told] as `METHOD path`, whether it was answered or not.
class EditRig implements HttpClientAdapter {
  EditRig([Map<String, Object?>? sections])
    : store = FakeSectionRig(sections ?? filledProfile());

  static const server = AraServer(hostname: 'rig.test', port: 1);

  final FakeSectionRig store;
  String? activeId = 'p1';
  final names = {'p1': 'Backyard', 'p2': 'Travel'};

  /// The devices the profile remembers. Null: the rig cannot say.
  List<Map<String, Object?>>? gear = [
    gearJson('camera', 'cam', name: 'Main camera'),
    gearJson('telescope', 'mount', name: 'Mount'),
    gearJson('filterwheel', 'wheel', name: 'Wheel'),
    gearJson('focuser', 'focus', name: 'Focuser'),
    gearJson('switch', 'power', name: 'Power box'),
    gearJson('switch', 'dew', name: 'Dew box', number: 1),
  ];

  final told = <String>[];
  final sent = <String, Object?>{};

  /// Nobody answers.
  var off = false;

  /// Paths whose write lands while its answer is lost, once each.
  final lost = <String>{};

  /// Called before a write lands, by its path (what another device does then).
  final before = <String, void Function()>{};

  /// As the daemon does (`GuidingDefaults.FollowGuideOptics`): other guide
  /// optics bring their own minimum moves.
  var guideOpticsSetMinimumMove = false;

  /// Paths whose writes are refused: status and detail.
  final refuse = <String, (int, String)>{};

  Dio _dio() =>
      Dio(BaseOptions(baseUrl: server.baseUrl))..httpClientAdapter = this;
  ProfileApi api() => ProfileApi(server, dio: _dio());

  /// One a use: the editor closes it when it is done.
  ProfileGearApi gearApi() => ProfileGearApi(server, dio: _dio());

  List<String> get landed => [for (final p in store.puts) p.section];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    Never silence() => throw DioException(
      requestOptions: options,
      type: DioExceptionType.connectionError,
      error: 'the rig is off',
    );
    if (off) silence();
    final path = options.path;
    final write = options.method != 'GET';
    if (write) {
      before.remove(path)?.call();
      told.add('${options.method} $path');
      sent[path] = options.data;
      if (refuse[path] case (final status, final detail)?) {
        return _json({'detail': detail}, status);
      }
    }
    final ResponseBody answer;
    if (path == '/api/v1/profiles') {
      answer = _json({
        'active_id': activeId,
        'profiles': [
          for (final MapEntry(:key, :value) in names.entries)
            {'id': key, 'name': value},
        ],
      });
    } else if (path.startsWith('/api/v1/profiles/')) {
      final id = path.split('/')[4];
      if (path.endsWith('/select')) {
        activeId = id;
      } else {
        names[id] = (options.data as Map)['name'] as String;
      }
      answer = _json(const <String, Object?>{});
    } else if (path == '/api/v1/equipment/remembered') {
      answer = gear == null
          ? _json(const <String, Object?>{}, 500)
          : _json({'profile_id': activeId, 'devices': gear});
    } else if (path.startsWith('/api/v1/equipment/')) {
      answer = _json(const <String, Object?>{});
    } else {
      if (write && guideOpticsSetMinimumMove && path.endsWith('/phd2')) {
        final now = store.sectionOf('phd2')! as Map;
        final body = {...options.data as Map};
        if (body['guide_focal_length'] != now['guide_focal_length']) {
          options.data = {...body, 'minimum_move': 0.33, 'dec_minimum_move': 0.44};
        }
      }
      answer = await store.fetch(options, requestStream, cancelFuture);
    }
    if (write && lost.remove(path)) silence();
    return answer;
  }

  ResponseBody _json(Object? body, [int status = 200]) =>
      ResponseBody.fromString(
        jsonEncode(body),
        status,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      );
}

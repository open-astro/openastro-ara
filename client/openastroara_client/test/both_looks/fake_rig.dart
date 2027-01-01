import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../helpers/fake_box.dart' show suiteSample;
import '../support/fake_section_rig.dart' show rigDefaults, rigStorage;
import '../support/guide_log_text.dart';

/// A whole rig for a widget test, at the HTTP level: every device connected,
/// a guider guiding, one night in the library and one saved sequence. Both
/// looks read it through their real providers, so a test can press its way to
/// any page. `HttpOverrides.global = FakeRig()` puts it in place.
///
/// [answers] is the whole rig: a path and the JSON (or bytes) its GET answers. A path
/// that is not there answers 404, which is how the daemon says "none". Adding
/// what a new page reads is one line here. A write answers its [replies], or an
/// empty object.
class FakeRig extends HttpOverrides {
  FakeRig([Map<String, Object?> changes = const {}])
    : answers = {...rigAnswers(), ...changes};

  final Map<String, Object?> answers;

  /// What a write answers, by its path.
  final replies = <String, Object?>{};

  /// What it does on a write whose answer is then lost on the way, by its path.
  final lost = <String, void Function()>{};

  /// Writes it says no to: the status and the reason, by their path.
  final refuse = <String, (int, String)>{};

  /// Writes it takes at once and answers only when this is done, by their path.
  final slow = <String, Future<void>>{};

  /// The next writes it refuses with a 409 and this whole body, by their path:
  /// one body a write, then it takes them again.
  final refuseNext = <String, List<Map<String, Object?>>>{};

  /// What it does not answer when the app reads it, by its path.
  final silent = <String>{};

  /// What it answers only when this is done when the app reads it, by its path.
  final slowReads = <String, Future<void>>{};

  /// Its computer is off: nobody answers.
  var off = false;

  /// What the app told the rig to do: the paths of its writes, in order.
  final told = <String>[];

  /// What the app read, in order.
  final asked = <String>[];

  /// The last thing the app sent to a path.
  final sent = <String, Object?>{};

  /// The paths asked for that the rig has no answer to (for a new page).
  final unknown = <String>{};

  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

/// A picture: the smallest PNG there is.
final onePixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNo'
  'aGgAAAMEAYFL09IQAAAAAElFTkSuQmCC',
);

const _connected = {'device_id': 'd', 'state': 'connected'};

const _guideLog = 'PHD2_GuideLog_2026-10-03_205800.txt';

Map<String, Object?> rigAnswers() {
  final now = DateTime.now().toUtc();
  final stamp = now.toIso8601String();
  Map<String, Object?> alpaca(Object? value) => {
    'Value': value,
    'ErrorNumber': 0,
    'ErrorMessage': '',
  };
  return {
    // Its AlpacaBridge: everything is up to date, looked up just now.
    '/management/v1/description': alpaca({
      'Manufacturer': 'OpenAstro.net',
      'ClockSynchronized': true,
      'SyncSystemClockFromClients': true,
    }),
    '/management/v1/suite/status': alpaca({
      ...suiteSample('up_to_date'),
      'CheckedAt': now.millisecondsSinceEpoch ~/ 1000,
    }),
    '/management/v1/update/status': alpaca({
      'InstalledVersion': '7.2.0',
      'UpdateAvailable': false,
      'RigBusy': null,
      'Installer': {'State': 'idle'},
    }),
    '/api/v1/server/busy': {'busy': false, 'reason': null},
    for (final MapEntry(:key, :value) in rigDefaults.entries)
      '/api/v1/profile/$key': value,
    '/api/v1/profile/storage': rigStorage,
    // Chosen, so the app does not ask for it over the page a test opens.
    '/api/v1/profile/cooling-fan': {'device_id': 'd', 'port_id': 1},
    '/api/v1/profile/site': {
      ...rigDefaults['site']!,
      'latitude_deg': 41.0,
      'longitude_deg': -74.0,
    },
    '/api/v1/equipment/camera': {
      ..._connected,
      'name': 'ASI2600MC',
      'capabilities': {
        'has_cooler': true,
        'can_set_temperature': true,
        'sensor_type': 'rggb',
        'bayer_pattern': 'RGGB',
        'sensor_width': 6248,
        'sensor_height': 4176,
        'pixel_size_um': 3.76,
        'min_gain': 0,
        'max_gain': 500,
        'min_offset': 0,
        'max_offset': 100,
        'min_bin_x': 1,
        'max_bin_x': 4,
        'min_bin_y': 1,
        'max_bin_y': 4,
      },
      'runtime': {
        'state': 'idle',
        'ccd_temperature': -10.0,
        'cooler_power_pct': 34,
        'cooler_on': true,
        'cooler_setpoint_c': -10,
      },
    },
    '/api/v1/equipment/camera/live-stack': {'enabled': false, 'stack_seq': 0},
    '/api/v1/equipment/telescope': {
      ..._connected,
      'name': 'Mount',
      'capabilities': {
        'can_find_home': true,
        'can_park': true,
        'can_unpark': true,
        'can_slew': true,
        'can_sync': true,
        'can_set_tracking': true,
        'can_move_axis': true,
        'supported_sidereal_rates': ['sidereal', 'lunar', 'solar'],
        'move_axis_rate_bands_deg_per_sec': [
          {'min': 0.0, 'max': 4.0},
        ],
      },
      'runtime': {
        'state': 'idle',
        'tracking': true,
        'tracking_rate': 'sidereal',
        'at_home': false,
        'parked': false,
        'right_ascension_hours': 5.5,
        'declination_degrees': 22.0,
      },
    },
    '/api/v1/equipment/focuser': {
      ..._connected,
      'name': 'EAF',
      'capabilities': {
        'min_position': 0,
        'max_position': 60000,
        'absolute_focuser': true,
        'can_temp_comp': true,
        'step_size_um': 4.0,
      },
      'runtime': {'state': 'idle', 'position': 31250, 'temperature': 8.4},
    },
    '/api/v1/equipment/filterwheel': {
      ..._connected,
      'name': 'EFW',
      'slots': [
        for (final (i, n) in ['L', 'R', 'G', 'B', 'Ha'].indexed)
          {'position': i, 'name': n},
      ],
      'runtime': {'state': 'idle', 'current_slot': 0},
    },
    '/api/v1/equipment/rotator': {
      ..._connected,
      'name': 'Rotator',
      'capabilities': {'can_reverse': true, 'step_size': 0.1},
      'runtime': {
        'state': 'idle',
        'sky_angle_deg': 10.0,
        'mechanical_angle_deg': 10.0,
        'reverse': false,
      },
    },
    '/api/v1/equipment/flatdevice': {
      ..._connected,
      'name': 'Flat panel',
      'runtime': {
        'state': 'idle',
        'has_cover': true,
        'has_calibrator': true,
        'max_brightness': 255,
        'cover_open': true,
        'light_on': false,
        'brightness': 0,
      },
    },
    '/api/v1/equipment/dome': {
      ..._connected,
      'name': 'Dome',
      'capabilities': {
        'can_find_home': true,
        'can_park': true,
        'can_set_azimuth': true,
        'can_set_park': true,
        'can_set_shutter': true,
        'can_sync_azimuth': true,
      },
      'runtime': {
        'state': 'idle',
        'azimuth_deg': 180.0,
        'shutter_open': true,
        'at_home': false,
        'parked': false,
        'following': false,
      },
    },
    '/api/v1/equipment/observingconditions': {
      ..._connected,
      'name': 'Weather',
      'captured_at': stamp,
      'wind_speed_ms': 2.0,
      'humidity_pct': 60.0,
      'temperature_c': 8.0,
      'dew_point_c': 1.0,
    },
    '/api/v1/equipment/safetymonitor': {
      ..._connected,
      'name': 'Safety',
      'safe': true,
      'last_transition_at': stamp,
    },
    '/api/v1/safety/verdict': {'state': 'safe', 'reasons': <String>[]},
    '/api/v1/equipment/switch': [
      {
        ..._connected,
        'alpaca_device_number': 0,
        'name': 'Power box',
        'ports': [
          {
            'id': 0,
            'name': 'Dew A',
            'value': 0,
            'min': 0,
            'max': 1,
            'can_write': true,
          },
          {
            'id': 1,
            'name': 'Fan',
            'value': 0,
            'min': 0,
            'max': 1,
            'can_write': true,
          },
        ],
      },
    ],
    '/api/v1/equipment/guider': {
      ..._connected,
      'name': 'OpenAstro Guider',
      'runtime': {'state': 'guiding', 'rms_total_arcsec': 0.62},
    },
    // The Checklist's Guiding step: not ready tonight, a spot to move to.
    // One guide log, of a session that runs since half an hour ago (#1874).
    '/api/v1/equipment/guider/logs': [
      {
        'name': _guideLog,
        'size_bytes': 9000,
        'modified_utc': stamp,
      },
    ],
    '/api/v1/equipment/guider/logs/$_guideLog': utf8.encode(
      guideLogHead +
          guideLogSession(
            now.toLocal().subtract(const Duration(minutes: 30)),
            minutes: 30,
            ended: false,
          ),
    ),
    '/api/v1/equipment/guider/tuning': {
      'state': 'idle',
      'spot': {
        'ra_hours': 5.5,
        'dec_deg': 3,
        'altitude_deg': 58,
        'azimuth_deg': 170,
      },
      'assistant_needed': true,
      'ready_tonight': false,
      'now': {},
    },
    '/api/v1/profiles': {
      'active_id': 'p1',
      'profiles': [
        {'id': 'p1', 'name': 'Backyard'},
      ],
    },
    '/api/v1/sequences': {
      'items': [
        {'id': 'run', 'name': 'Horsehead', 'created_utc': stamp},
      ],
      'has_more': false,
    },
    // A plan that takes light frames, so Run has its dawn stop to offer.
    '/api/v1/sequences/run': {
      'id': 'run',
      'name': 'Horsehead',
      'body': {
        r'$type':
            'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'Horsehead',
        'Items': [
          {
            r'$type':
                'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
            'Name': 'Ha',
            'Items': [
              {
                r'$type':
                    'OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer',
                'ExposureTime': 300.0,
                'ImageType': 'LIGHT',
              },
            ],
          },
        ],
      },
    },
    '/api/v1/sessions': {
      'items': [
        {
          'id': 'night',
          'target_name': 'Horsehead',
          'session_start_utc': stamp,
          'session_end_utc': stamp,
          'total_frames': 1,
          'light_frames': 1,
          'filters_used': ['L'],
        },
      ],
      'has_more': false,
    },
    '/api/v1/frames/frame/preview': onePixel,
    '/api/v1/frames/frame/histogram': {
      'bins': [for (var i = 0; i < 64; i++) i],
      'mean_adu': 900,
      'median': 880,
      'width': 6248,
      'height': 4176,
      'bit_depth': 16,
      'stars': 120,
      'hfr': 2.1,
    },
    '/api/v1/sessions/night/frames': {
      'items': [
        {
          'id': 'frame',
          'frame_type': 'light',
          'filter_name': 'L',
          'exposure_seconds': 60,
          'captured_utc': stamp,
        },
      ],
      'has_more': false,
    },
    '/api/v1/server/time-sync': {'synced': true, 'source': 'ntp'},
    // What the profile remembers, for editing it.
    '/api/v1/equipment/remembered': {
      'profile_id': 'p1',
      'devices': [
        {
          'unique_id': 'cam',
          'name': 'ASI2600MC',
          'type': 'camera',
          'host_name': 'bridge',
          'ip_address': '10.0.0.5',
          'ip_port': 11111,
          'alpaca_device_number': 0,
          'use_https': false,
        },
      ],
    },
    '/api/v1/equipment/driver/camera': {'driver_version': '1.2'},
    '/api/v1/equipment/guider/darklibrary/status': {
      'connected': true,
      'status': <String, Object?>{},
    },
    '/api/v1/calibration/dark-library/status': <String, Object?>{},
    // A night with every calibration frame on file.
    '/api/v1/calibration/sessions': {
      'items': [_covered],
      'has_more': false,
    },
    '/api/v1/calibration/sessions/night': _covered,
    '/api/v1/client-settings': {'settings': <String, Object?>{}},
    '/api/v1/notifications': {'items': <Object?>[], 'has_more': false},
    '/api/v1/faults': {'items': <Object?>[], 'has_more': false},
    '/api/v1/server/info': {
      'server_uuid': 'rig',
      'version': '1.0.0',
      'camera_turns': true,
    },
    '/api/v1/server/state': {'pending_restart': null},
    '/api/v1/end-night/status': {
      'state': 'idle',
      'run_id': null,
      'cancellable': false,
      'cancel_requested': false,
      'steps': <Object?>[],
      'host_actions': ['shut_down', 'restart'],
    },
  };
}

const _covered = {
  'id': 'night',
  'target_name': 'Horsehead',
  'matching_flats_available': true,
  'matching_darks_available': true,
  'matching_bias_available': true,
};

class _Client implements HttpClient {
  _Client(this._rig);
  final FakeRig _rig;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _rig.off
      ? throw const SocketException('the rig is off')
      : _Request(_rig, method, url);

  // The knobs (timeouts, certificates) and close().
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this._rig, this.method, this.uri);
  final FakeRig _rig;
  @override
  final String method;
  @override
  final Uri uri;
  @override
  final HttpHeaders headers = _Headers(const {});

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    final body = [await for (final part in stream) ...part];
    if (body.isEmpty) return;
    try {
      _rig.sent[uri.path] = jsonDecode(utf8.decode(body));
    } on FormatException {
      // A file, not JSON: no test reads it.
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final path = uri.path;
    if (method == 'GET') {
      _rig.asked.add(path);
      if (_rig.silent.contains(path)) throw const SocketException('no answer');
      if (_rig.slowReads[path] case final answered?) await answered;
    }
    final answer = _rig.answers[path];
    if (answer is Uint8List) return _Response(200, answer);
    if (method != 'GET') {
      _rig.told.add(path);
      if (_rig.slow[path] case final answered?) await answered;
      if (_rig.lost[path] case final taken?) {
        taken();
        throw const SocketException('lost');
      }
      if (_rig.refuse[path] case (final status, final detail)?) {
        return _Response(status, utf8.encode(jsonEncode({'detail': detail})));
      }
      if (_rig.refuseNext[path] case final next? when next.isNotEmpty) {
        return _Response(409, utf8.encode(jsonEncode(next.removeAt(0))));
      }
      return _Response(
        200,
        utf8.encode(jsonEncode(_rig.replies[path] ?? const <String, Object?>{})),
      );
    }
    if (_rig.answers.containsKey(path)) {
      return _Response(200, utf8.encode(jsonEncode(answer)));
    }
    _rig.unknown.add(path);
    return _Response(404, utf8.encode('{}'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this._bytes);
  final List<int> _bytes;

  @override
  final int statusCode;
  @override
  String get reasonPhrase => '';
  @override
  bool get isRedirect => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  int get contentLength => _bytes.length;
  @override
  final HttpHeaders headers = _Headers({
    'content-type': ['application/json'],
    'etag': ['"v1"'],
  });

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(_bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers implements HttpHeaders {
  _Headers(this._all);
  final Map<String, List<String>> _all;

  @override
  void forEach(void Function(String name, List<String> values) action) =>
      _all.forEach(action);
  @override
  List<String>? operator [](String name) => _all[name.toLowerCase()];
  @override
  String? value(String name) => _all[name.toLowerCase()]?.firstOrNull;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

import 'dart:math' as math;

import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/services/tonight_sky_api.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_monitor_state.dart';
import 'package:openastroara/state/sky_atlas/tonight_sky_state.dart';

import 'fake_rig.dart';

/// What the full pages show on a night with something in every part of them,
/// for the tests of a phone held sideways.

TonightSkyObject _target(
  String id,
  String name,
  String type,
  double ra,
  double dec,
  double altitude, {
  double score = 50,
  double hours = 5,
  TonightFraming framing = TonightFraming.goodFit,
}) => TonightSkyObject(
  id: id,
  name: name,
  type: type,
  magnitude: 6,
  raDeg: ra,
  decDeg: dec,
  altitudeDeg: altitude,
  maxAltitudeDeg: altitude + 7,
  hoursLeft: hours,
  score: score,
  transitUtc: DateTime.now().toUtc().add(const Duration(hours: 2)),
  windowStartUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
  windowEndUtc: DateTime.now().toUtc().add(const Duration(hours: 8)),
  framing: framing,
  scoreReasons: const ['High for 5 hours', 'The moon is down until 03:10'],
);

final bestTonight = tonightsBestProvider.overrideWith(
  (ref) async => [
    _target('M42', 'Orion Nebula', 'HII', 83.8, -5.4, 37, score: 90),
    _target('M45', 'Pleiades', 'OCl', 56.8, 24.1, 72, score: 80, hours: 6, framing: TonightFraming.tooBig),
    _target('M31', 'Andromeda Galaxy', 'G', 10.7, 41.3, 60, score: 70, hours: 4, framing: TonightFraming.tooBig),
    _target('M1', 'Crab Nebula', 'SNR', 83.6, 22, 47, score: 60, hours: 7, framing: TonightFraming.tooSmall),
    _target('M81', "Bode's Galaxy", 'G', 148.9, 69.1, 35, score: 55, hours: 8),
    _target('M33', 'Triangulum Galaxy', 'G', 23.5, 30.7, 55, score: 50, hours: 3.5),
    _target('NGC2244', 'Rosette Nebula', 'Cl+N', 97.9, 4.9, 31, score: 45),
  ],
);

/// A [MonitorState] that stays as it is.
class FixedMonitor extends MonitorState {
  FixedMonitor(this.shows);
  final MonitorSnapshot shows;
  @override
  MonitorSnapshot build() => shows;
}

final monitorAsOf = DateTime(2026, 12, 12, 21, 14);

/// A run on M 42 in its 43rd frame of 90, everything well.
MonitorSnapshot monitorBusy({
  MonitorVerdict verdict = const MonitorVerdict(
    MonitorVerdictKind.allGood,
    MonitorStatus.normal,
    target: 'M 42',
  ),
  MonitorNowWord word = MonitorNowWord.exposing,
}) {
  DateTime at(int h, int m) => DateTime(2026, 12, h < 12 ? 13 : 12, h, m);
  return MonitorSnapshot(
    asOf: monitorAsOf,
    verdict: verdict,
    now: MonitorNow(
      status: MonitorStatus.working,
      word: word,
      target: 'M 42',
      filter: 'Ha',
      subSeconds: 120,
      frameEndsAt: word == MonitorNowWord.exposing
          ? monitorAsOf.add(const Duration(seconds: 72))
          : null,
      frameSeconds: 120,
      frame: 43,
      frames: 90,
      targetSecondsLeft: 94 * 60,
      filters: const [
        (filter: 'L', done: 30, total: 30, inHand: false),
        (filter: 'Ha', done: 12, total: 60, inHand: true),
      ],
    ),
    upNext: [
      MonitorUpNext(
        MonitorUpKind.nextFrame,
        at: monitorAsOf.add(const Duration(seconds: 72)),
        frame: 44,
        name: 'Ha',
      ),
      MonitorUpNext(MonitorUpKind.nextTarget, name: 'Pleiades', at: at(22, 50)),
      MonitorUpNext(MonitorUpKind.park, at: at(3, 40)),
    ],
    target: MonitorTarget(
      name: 'M 42',
      longName: 'Orion Nebula',
      status: MonitorStatus.normal,
      word: MonitorTargetWord.tracking,
      imagingTo: at(22, 50),
      maxAltitudeDeg: 44,
      transit: at(23, 30),
      moonPct: 12,
      curve: [
        for (var i = 0; i <= 40; i++) 20 + 24 * math.sin(math.pi * i / 40),
      ],
      spanStart: at(19, 0),
      spanEnd: at(4, 0),
    ),
    flip: MonitorFlip(state: 'due_at', at: at(22, 34)),
    safety: const MonitorSafety(status: MonitorStatus.normal, safe: true),
    conditions: const MonitorConditions(
      weather: MonitorWeather(
        status: MonitorStatus.normal,
        cells: [
          (cell: MonitorWeatherCell.cloud, value: 8, overLimit: null),
          (cell: MonitorWeatherCell.air, value: 6, overLimit: null),
          (cell: MonitorWeatherCell.humidity, value: 62, overLimit: null),
          (cell: MonitorWeatherCell.wind, value: 9, overLimit: null),
        ],
      ),
      rig: MonitorRigTemps(
        sensorC: -10,
        sensorTargetC: -10,
        coolerPowerPct: 34,
        focuserC: 8.4,
      ),
    ),
    guider: MonitorGuider(
      status: MonitorStatus.normal,
      word: MonitorGuiderWord.guiding,
      rms: 0.62,
      ra: 0.44,
      dec: 0.43,
      trace: [
        for (var i = 0; i < 60; i++)
          (
            ra: 0.9 * math.sin(i * 1.7) * math.cos(i * 0.31),
            dec: 0.8 * math.sin(i * 2.3 + 1) * math.cos(i * 0.17),
          ),
      ],
      rmsPerFrame: const [0.6, 0.62, 0.58, 0.61, 0.66, 0.62],
    ),
    lastFrame: MonitorLastFrame(
      frames: [
        for (var i = 0; i < 12; i++)
          MonitorFrame(
            id: 'frame',
            hfr: 2.05 + 0.01 * (i % 6),
            stars: 116 + i % 6,
            background: 900,
          ),
      ],
    ),
    night: MonitorNight(
      darkStart: at(19, 0),
      darkEnd: at(4, 0),
      blocks: [
        (name: 'Orion Nebula', start: at(19, 40), end: at(22, 50), progress: 0.48),
        (name: 'Pleiades', start: at(22, 50), end: at(3, 40), progress: null),
      ],
      flipAt: at(22, 34),
      parkAt: at(3, 40),
      imagedSeconds: 86 * 60,
    ),
  );
}

/// No run: what the rig's own readings still say.
MonitorSnapshot monitorIdle() {
  final busy = monitorBusy();
  return MonitorSnapshot(
    asOf: monitorAsOf,
    verdict: const MonitorVerdict(
      MonitorVerdictKind.noPlan,
      MonitorStatus.normal,
    ),
    now: const MonitorNow(status: MonitorStatus.normal, word: MonitorNowWord.idle),
    flip: const MonitorFlip(state: null),
    safety: busy.safety,
    conditions: busy.conditions,
    lastFrame: const MonitorLastFrame(),
    night: MonitorNight(
      darkStart: busy.night.darkStart,
      darkEnd: busy.night.darkEnd,
    ),
  );
}

class _Imaging extends SequenceRunStateNotifier {
  @override
  Future<SequenceRunStateInfo?> build() async => const SequenceRunStateInfo(
    sequenceId: 'run',
    runId: 'now',
    state: SequenceRunState.running,
  );
}

/// A plan is taking frames.
final imagingRun = sequenceRunStateProvider.overrideWith(_Imaging.new);

Map<String, Object?> _frame(String id, String filter, DateTime at, [int rating = 0]) => {
  'id': id,
  'frame_type': 'light',
  'filter_name': filter,
  'exposure_seconds': 120,
  'captured_utc': at.toIso8601String(),
  'hfr': 2.1,
  'star_count': 118,
  'rating': rating,
};

Map<String, Object?> _session(String id, String target, DateTime start, int lights, List<String> filters) => {
  'id': id,
  'target_name': target,
  'session_start_utc': start.toIso8601String(),
  'session_end_utc': start.add(const Duration(hours: 5)).toIso8601String(),
  'total_frames': lights,
  'light_frames': lights,
  'filters_used': filters,
};

/// Three nights in the Library, frames in the Album and numbers in Stats.
FakeRig fullNightRig({Object? picture}) {
  final start = DateTime.utc(2026, 12, 12, 20);
  final day = DateTime.now();
  String date(int ago) =>
      day.subtract(Duration(days: ago)).toIso8601String().substring(0, 10);
  Map<String, Object?> page(List<Object?> items) => {
    'items': items,
    'has_more': false,
  };
  return FakeRig({
    if (picture != null) ...{
      '/api/v1/frames/frame/preview': picture,
      for (final (id, n) in [('one', 42), ('two', 64), ('three', 18)])
        for (var i = 0; i < n; i++) '/api/v1/frames/$id-$i/thumbnail': picture,
    },
    '/api/v1/sessions': page([
      _session('one', 'Orion Nebula', start, 42, ['L', 'Ha']),
      _session('two', 'Pleiades', start.subtract(const Duration(days: 1)), 64, ['L']),
      _session('three', 'Andromeda', start.subtract(const Duration(days: 4)), 18, ['L', 'R']),
    ]),
    for (final (id, n, filters) in [
      ('one', 42, ['L', 'Ha']),
      ('two', 64, ['L']),
      ('three', 18, ['L', 'R']),
    ])
      '/api/v1/sessions/$id/frames': page([
        for (var i = 0; i < n; i++)
          _frame(
            '$id-$i',
            filters[i % filters.length],
            start.add(Duration(minutes: 3 * i)),
            i == 1 ? 4 : 0,
          ),
      ]),
    '/api/v1/stats/overview': {
      'total_sessions': 14,
      'total_frames': 812,
      'total_light_frames': 640,
      'total_integration_hours': 32.5,
      'unique_targets_imaged': 9,
      'first_image_utc': '2026-10-02T20:00:00Z',
      'last_image_utc': '2026-12-12T23:40:00Z',
    },
    '/api/v1/stats/calendar': {
      'days': [
        for (final (ago, hours) in [
          (1, 5.5), (2, 3.0), (5, 6.2), (9, 1.4), (10, 4.0), (16, 2.2), (17, 5.0),
          (23, 6.0), (24, 0.8), (31, 3.5), (38, 4.4), (44, 2.0), (80, 3.0),
        ])
          {
            'date': date(ago),
            'frame_count': (hours * 20).round(),
            'integration_hours': hours,
            'targets_imaged': ['M 42'],
          },
      ],
    },
    '/api/v1/stats/best-frames': {
      'frames': [
        for (final (i, name, score) in [
          (0, 'Orion Nebula', 94.0),
          (1, 'Pleiades', 91.5),
          (2, 'Andromeda', 88.0),
          (3, 'Pleiades', 84.0),
          (4, 'Orion Nebula', 81.0),
        ])
          {
            'frame_id': 'one-$i',
            'target_name': name,
            'captured_utc': '2026-12-1${i}T21:10:00Z',
            'composite_score': score,
            'filter_name': i.isEven ? 'L' : 'Ha',
          },
      ],
    },
    '/api/v1/stats/guiding': {
      'mean_rms_arcsec': 0.66,
      'p95_rms_arcsec': 0.9,
      'samples': [
        for (var i = 0; i < 6; i++)
          {
            'timestamp': start.add(Duration(minutes: 3 * i)).toIso8601String(),
            'rms_arcsec': 0.6 + i / 50,
            'ra_rms': 0.44,
            'dec_rms': 0.43,
          },
      ],
    },
    '/api/v1/stats/guiding-night': {
      'tuning_enabled': true,
      'measured_frames': 42,
      'changes': [
        {
          'at_utc': '2026-12-12T21:05:00Z',
          'setting': 'ra_aggressiveness',
          'from': 0.7,
          'to': 0.6,
          'outcome': 'kept',
        },
      ],
      'flagged_frames': [
        {
          'frame_id': 'one-3',
          'captured_utc': '2026-12-12T21:12:00Z',
          'target_name': 'Orion Nebula',
          'guiding': {
            'ra_rms_arcsec': 1.1,
            'dec_rms_arcsec': 0.6,
            'total_rms_arcsec': 1.25,
            'rms_high': true,
            'night_median_rms_arcsec': 0.62,
          },
        },
      ],
    },
    '/api/v1/stats/achievements': {
      'total_nights_imaged': 14,
      'longest_streak_nights': 3,
      'current_streak_nights': 2,
      'longest_night_hours': 6.2,
      'total_integration_hours': 32.5,
      'unique_targets_imaged': 9,
      'total_light_frames': 640,
      'first_light_utc': '2026-10-02T20:00:00Z',
      'milestones': [
        for (final (i, title) in [
          'First light', 'Ten hours', 'Ten nights', 'Hundred hours',
        ].indexed)
          {
            'id': 'm$i',
            'title': title,
            'description': 'Badge $title',
            'achieved': i < 3,
            'threshold': 10,
            'current': 9,
          },
      ],
    },
    '/api/v1/stats/album-frames': {
      'total_lights': 40,
      'frames': [
        for (final (name, n) in [
          ('M 42', 700), ('M 45', 160), ('M 31', 90), ('M 1', 30), ('M 81', 20), ('M 13', 5),
        ])
          {
            'frame_id': 'album-$name',
            'width': 6248,
            'height': 4176,
            'captured_utc': '2026-12-12T21:05:00Z',
            'exposure_seconds': n * 60,
            'filter_name': 'L',
            'target_name': name,
            'updated_utc': '2026-12-12T21:05:00Z',
          },
      ],
    },
  });
}

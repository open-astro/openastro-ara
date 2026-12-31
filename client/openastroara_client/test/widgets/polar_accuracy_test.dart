import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/models/server.dart';
import 'package:openastroara/models/ws_event.dart';
import 'package:openastroara/services/polar_align_api.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/widgets/imaging/polar_accuracy.dart';
import 'package:openastroara/widgets/imaging/polar_align_readout.dart' show BoltNudgeTracker;

final _en = lookupAppLocalizations(const Locale('en'));

WsEvent _event(String type, Map<String, dynamic> payload) =>
    WsEvent(seq: 1, type: type, ts: DateTime.utc(2026, 12, 17), payload: payload);

const _precisionJson = <String, dynamic>{
  'count': 3,
  'done': 3,
  'measurements': [
    {'altitude_error_arcmin': -0.2, 'azimuth_error_arcmin': 1.8, 'total_error_arcmin': 1.81, 'total_sigma_arcmin': 0.82},
    {'altitude_error_arcmin': -0.1, 'azimuth_error_arcmin': 1.2, 'total_error_arcmin': 1.2, 'total_sigma_arcmin': 0.8},
  ],
  'mean_total_arcmin': 1.5,
  'spread_total_arcmin': 0.42,
  'stated_sigma_arcmin': 0.81,
  'finished_utc': '2026-12-17T03:00:00Z',
  'previous': {
    'finished_utc': '2026-12-10T03:00:00Z',
    'count': 3,
    'mean_total_arcmin': 2.0,
    'spread_total_arcmin': 1.1,
    'stated_sigma_arcmin': 0.9,
  },
};

const _driftJson = <String, dynamic>{
  'error_arcmin': 2.4,
  'lower_bound': false,
  'sigma_arcmin': 0.72,
  'rough': true,
  'measured_utc': '2026-12-17T04:00:00Z',
  'seconds': 600,
  'dec_deg': 0.4,
  'agreement': 'drift_higher',
  'compared_error_arcmin': 0.3,
  'compared_sigma_arcmin': 0.2,
  'after_alignment': true,
};

/// A stub daemon that records each request's path and body.
class _Daemon implements HttpClientAdapter {
  final seen = <(String, Object?)>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    seen.add(('${options.method} ${options.path}', options.data));
    return ResponseBody.fromString('', 202);
  }
}

void main() {
  group('P3 honest readout', () {
    test('every live step says whether the smoothed readout is steady', () {
      const base = PolarAlignLive(phase: PolarAlignStates.adjusting, liveSamples: 0);
      expect(polarSteadyText(_en, base), 'Waiting for readings…');
      expect(polarSteadyText(_en, base.copyWith(liveSamples: 3)), 'Settling…');
      expect(polarSteadyText(_en, base.copyWith(liveSamples: 8, steady: true)), 'Steady');
      expect(polarSteadyText(_en, const PolarAlignLive(phase: PolarAlignStates.checked)), isNull, reason: 'only in the live loop');
    });

    test('an unsigned error always carries its ± or says its accuracy is unknown', () {
      expect(polarUnsignedWithSigma(_en, -0.31, 0.79), '0.3′ ± 0.8′');
      expect(polarUnsignedWithSigma(_en, 0.31, null), '0.3′ (accuracy unknown)');
    });

    test('progress events fold the steady flag, the sample count and each axis σ', () {
      final live = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.adjusting),
        _event(PolarAlignWsEvents.progress, {
          'iteration': 4,
          'altitude_error_arcmin': -0.27,
          'azimuth_error_arcmin': 0.5,
          'total_error_arcmin': 0.57,
          'total_sigma_arcmin': 0.3,
          'altitude_sigma_arcmin': 0.1,
          'azimuth_sigma_arcmin': 0.28,
          'live_samples': 6,
          'live_sigma_arcmin': 0.05,
          'steady': true,
        }),
      )!;
      expect((live.liveSamples, live.steady), (6, true));
      expect((live.altSigmaArcmin, live.azSigmaArcmin), (0.1, 0.28));
    });

    test('in Single nobody is told to turn a knob while the motors turn it', () {
      PolarAlignLive motors(String state) => PolarAlignLive(
            phase: PolarAlignStates.adjusting,
            liveSamples: 0,
            correction: PolarAlignerRun(state: state),
          );
      expect(polarSteadyText(_en, motors(PolarAlignerStates.moving), single: true), 'Waiting for readings…');
      expect(polarSteadyText(_en, motors(PolarAlignerStates.measuring), single: true), 'Tap Take frame to measure again');
      expect(polarSteadyText(_en, motors(PolarAlignerStates.stopped), single: true), 'Turn a knob, then tap Take frame');
    });

    test('a rig that does not count its readings gets no steadiness line; a count of 0 still means waiting', () {
      const before = PolarAlignLive(phase: PolarAlignStates.adjusting, liveSamples: 6);
      const reading = {'iteration': 4, 'total_error_arcmin': 0.57};
      PolarAlignLive after(Map<String, dynamic> payload) =>
          foldPolarAlignEvent(before, _event(PolarAlignWsEvents.progress, payload))!;
      expect(polarSteadyText(_en, after(reading)), isNull);
      expect(polarSteadyText(_en, after({...reading, 'live_samples': 0})), 'Waiting for readings…');

      PolarAlignLive read(Map<String, dynamic> status) =>
          liveFromStatus(PolarAlignStatus.fromJson({'state': 'adjusting', ...status}));
      expect(polarSteadyText(_en, read(const {})), isNull);
      expect(polarSteadyText(_en, read(const {'live_samples': 0})), 'Waiting for readings…');
    });

    test('a live photo that did not solve is no longer Steady; one that did stays so', () {
      const live = PolarAlignLive(phase: PolarAlignStates.adjusting, liveSamples: 8, steady: true);
      PolarAlignLive after(bool solved) => foldPolarAlignEvent(
          live, _event(PolarAlignWsEvents.frameComplete, {'frame_id': 'live-9', 'solved': solved}))!;
      expect(polarSteadyText(_en, after(false)), 'Settling…');
      expect(polarSteadyText(_en, after(true)), 'Steady');
    });

    test('one odd reading does not say the bolt was turned the wrong way; the next that agrees does', () {
      var live = const PolarAlignLive();
      final bolt = BoltNudgeTracker();
      void reading(int i, double alt, {bool? confirmed}) {
        live = foldPolarAlignEvent(live, _event(PolarAlignWsEvents.progress, {
          'iteration': i,
          'altitude_error_arcmin': alt,
          'azimuth_error_arcmin': 1.0,
          'reading_confirmed': ?confirmed,
        }))!;
        bolt.track(live);
      }

      reading(1, 4, confirmed: true);
      reading(2, 7, confirmed: false);
      expect(bolt.nudge, isNull);
      reading(3, 4, confirmed: true);
      expect(bolt.nudge, isNull, reason: 'it was one bad photo');
      reading(4, 7, confirmed: false);
      reading(5, 7.1, confirmed: true);
      expect(bolt.nudge, isTrue, reason: 'altitude, measured from before the turn');
      reading(6, 4);
      expect(bolt.nudge, isNull);
      reading(7, 7);
      expect(bolt.nudge, isTrue, reason: 'an older rig says nothing, and each reading counts');
    });

    testWidgets('the steady chip shows Steady once the readings agree', (tester) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const Scaffold(
          body: PolarSteadyIndicator(live: PolarAlignLive(phase: PolarAlignStates.adjusting, liveSamples: 8, steady: true)),
        ),
      ));
      expect(find.text('Steady'), findsOneWidget);
    });
  });

  group('P1 measurement spread', () {
    test('a run that turned less than the setting says so in the app words', () {
      const live = PolarAlignLive(turnSpreadDeg: 84, turnSpreadNote: 'rig sentence');
      expect(polarSpreadCutText(_en, live, 90),
          'Turned 84° in all, not the 90° set: a wider turn could lift the counterweight above level.');
      expect(polarSpreadCutText(_en, live, null), 'rig sentence', reason: 'the setting is not in: the rig words it');
      expect(polarSpreadCutText(_en, const PolarAlignLive(turnSpreadDeg: 60), 60), isNull);
    });

    test('the started event folds the spread, its note and the repeat-test mode', () {
      final live = foldPolarAlignEvent(
        const PolarAlignLive(driftCheck: PolarAlignDriftCheck(errorArcmin: 2)),
        _event(PolarAlignWsEvents.started, {
          'state': 'checking',
          'stage': 'verify',
          'mode': 'precision',
          'turn_spread_deg': 84.0,
          'turn_spread_note': 'cut',
        }),
      )!;
      expect((live.turnSpreadDeg, live.turnSpreadNote, live.precisionRun), (84.0, 'cut', true));
      expect(live.driftCheck?.errorArcmin, 2, reason: 'the last drift result stands across runs');
    });
  });

  group('P4 repeat test', () {
    test('the status parses the repeat test, its earlier test and the stored one', () {
      final s = PolarAlignStatus.fromJson({
        'state': 'checked',
        'precision': _precisionJson,
        'last_precision': _precisionJson['previous'],
      });
      final p = s.precision!;
      expect((p.count, p.done, p.measurements.length, p.finished), (3, 3, 2, true));
      expect((p.spreadTotalArcmin, p.statedSigmaArcmin), (0.42, 0.81));
      expect(p.previous!.spreadTotalArcmin, 1.1);
      expect(s.lastPrecision!.meanTotalArcmin, 2.0);
      expect(liveFromStatus(s).precisionRun, isTrue);
    });

    test('the result puts the real spread beside what each measurement said', () {
      final p = PolarAlignPrecision.tryParse(_precisionJson)!;
      expect(polarPrecisionResultText(_en, p), 'The results spread ± 0.4′; each measurement said ± 0.8′.');
      expect(polarPrecisionVerdictText(_en, p), "Each measurement's ± was honest.");
      final wide = PolarAlignPrecision.tryParse({..._precisionJson, 'spread_total_arcmin': 1.6})!;
      expect(polarPrecisionVerdictText(_en, wide), startsWith('The results scatter more than'));
      final moved = PolarAlignPrecision.tryParse({..._precisionJson, 'camera_moves': true})!;
      expect(polarPrecisionVerdictText(_en, moved), contains('do not prove that they are right'));
      expect(polarPrecisionResultText(_en, const PolarAlignPrecision(count: 3, done: 1)), isNull,
          reason: 'no spread from one measurement');
    });

    test('the earlier test reads with its date, spread and average', () {
      final s = PolarAlignPrecisionSummary.tryParse(_precisionJson['previous'])!;
      expect(polarPrecisionPreviousText(_en, s), startsWith('Earlier test (2026-12-'));
      expect(polarPrecisionPreviousText(_en, s), endsWith('): spread ± 1.1′, average 2.0′.'));
    });

    test('while it runs the line names the measurement being taken', () {
      final live = foldPolarAlignEvent(
        const PolarAlignLive(phase: PolarAlignStates.checking, precisionRun: true),
        _event(PolarAlignWsEvents.stage, {
          'stage': 'verify',
          'state': 'checking',
          'check_solves_done': 1,
          'precision': {'count': 3, 'done': 1, 'measurements': const []},
        }),
      )!;
      expect(polarPrecisionProgressText(_en, live), 'Measuring precision: 2 of 3');
    });

    test('Measure precision posts the repeat test with its count', () async {
      final d = _Daemon();
      final api = PolarAlignApi(const AraServer(hostname: 'x', port: 80), dio: Dio()..httpClientAdapter = d);
      await api.measurePrecision();
      expect(d.seen.single.$1, 'POST /api/v1/equipment/polaralign/precision');
      expect(d.seen.single.$2, {'count': 3});
    });
  });

  group('P5 drift cross-check', () {
    test('the drift reads about X ± Y (rough), or at least X for a lower bound', () {
      final d = PolarAlignDriftCheck.tryParse(_driftJson)!;
      expect(polarDriftText(_en, d), 'Guiding drift (10-minute test): about 2.4′ ± 0.7′ (rough)');
      final lower = PolarAlignDriftCheck.tryParse({..._driftJson, 'lower_bound': true})!;
      expect(polarDriftText(_en, lower), 'Guiding drift (10-minute test): at least 2.4′');
    });

    test('a disagreement is explained plainly, and an older drift says so', () {
      final d = PolarAlignDriftCheck.tryParse(_driftJson)!;
      expect(polarDriftExplainText(_en, d), startsWith('That is much more than the 0.3′ of Polar Align'));
      final unknown = PolarAlignDriftCheck.tryParse({..._driftJson, 'compared_error_arcmin': null})!;
      expect(polarDriftExplainText(_en, unknown), startsWith('That is much more than Polar Align says'));
      final lower = PolarAlignDriftCheck.tryParse({..._driftJson, 'agreement': 'drift_lower'})!;
      expect(polarDriftExplainText(_en, lower), startsWith('Drift reads less'));
      final older = PolarAlignDriftCheck.tryParse({..._driftJson, 'after_alignment': false})!;
      expect(polarDriftExplainText(_en, older), startsWith('Measured before this alignment'));
      final nothing = PolarAlignDriftCheck.tryParse({..._driftJson, 'agreement': null})!;
      expect(polarDriftExplainText(_en, nothing), isNull);
    });
  });
}

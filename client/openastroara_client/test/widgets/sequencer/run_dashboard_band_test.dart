import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/camera_status.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/equipment/camera_state.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/sequencer/run_event_ticker.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_run_state.dart';
import 'package:openastroara/models/tracking_calibration.dart';
import 'package:openastroara/state/tracking/tracking_probe_live_state.dart';
import 'package:openastroara/widgets/sequencer/run_dashboard_band.dart';
import 'package:openastroara/widgets/status_indicator.dart';

class _FakeRunNotifier extends SequenceRunStateNotifier {
  _FakeRunNotifier(this._v);
  final SequenceRunStateInfo? _v;
  @override
  Future<SequenceRunStateInfo?> build() async => _v;
}

/// A run whose state the test flips while the same widget tree stays mounted.
class _MutableRunNotifier extends SequenceRunStateNotifier {
  _MutableRunNotifier(this._v);
  SequenceRunStateInfo? _v;
  @override
  Future<SequenceRunStateInfo?> build() async => _v;
  void set(SequenceRunStateInfo? v) {
    _v = v;
    state = AsyncData(v);
  }
}

class _FixedProbe extends TrackingProbeLiveNotifier {
  _FixedProbe(this._v);
  final TrackingProbeLive? _v;
  @override
  TrackingProbeLive? build() => _v;
}

class _FakeWheel extends FilterWheelNotifier {
  _FakeWheel(this._v);
  final FilterWheelStatus? _v;
  @override
  Future<FilterWheelStatus?> build() async => _v;
}

class _FakePlan extends SimpleRunNotifier {
  _FakePlan(this._v);
  final SimpleRun _v;
  @override
  SimpleRun build() => _v;
}

class _FakeCamera extends CameraStatusNotifier {
  _FakeCamera(this._v);
  final CameraStatus? _v;
  @override
  Future<CameraStatus?> build() async => _v;
}

class _FixedTicker extends RunEventTickerNotifier {
  _FixedTicker(this._v);
  final List<RunTickerEvent> _v;
  @override
  List<RunTickerEvent> build() => _v;
}

Future<void> _pump(WidgetTester tester, SequenceRunStateInfo? run,
    {FilterWheelStatus? wheel, TrackingProbeLive? probe, SimpleRun plan = const SimpleRun(), CameraStatus? camera, List<RunTickerEvent>? events}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sequenceRunStateProvider.overrideWith(() => _FakeRunNotifier(run)),
        filterWheelProvider.overrideWith(() => _FakeWheel(wheel)),
        trackingProbeLiveProvider.overrideWith(() => _FixedProbe(probe)),
        simpleRunProvider.overrideWith(() => _FakePlan(plan)),
        cameraStatusProvider.overrideWith(() => _FakeCamera(camera)),
        if (events != null) runEventTickerProvider.overrideWith(() => _FixedTicker(events)),
      ],
      child: const MaterialApp(home: Scaffold(body: RunDashboardBand())),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('idle / no run → band absent (compose mood untouched)', (
    tester,
  ) async {
    await _pump(tester, null);
    expect(find.byKey(const Key('run-dashboard-band')), findsNothing);
    await _pump(
      tester,
      const SequenceRunStateInfo(state: SequenceRunState.completed),
    );
    expect(find.byKey(const Key('run-dashboard-band')), findsNothing);
  });

  testWidgets('frames landed so far show next to the instruction count', (
    tester,
  ) async {
    await _pump(
      tester,
      const SequenceRunStateInfo(
        sequenceId: 's',
        runId: 'r',
        state: SequenceRunState.running,
        instructionsCompleted: 5,
        instructionsTotal: 6,
        framesCaptured: 24,
      ),
    );
    expect(find.text('24 frames'), findsOneWidget);
    expect(find.text('5/6'), findsOneWidget);
  });

  testWidgets('#1596 a meridian wait shows its reason on the run badge', (tester) async {
    await _pump(
      tester,
      const SequenceRunStateInfo(
        sequenceId: 's',
        state: SequenceRunState.running,
        reasonCode: 'meridian',
        reasonText: 'Passing meridian — 00:10:00',
      ),
    );
    expect(find.textContaining('Passing meridian — 00:10:00'), findsWidgets);
  });

  testWidgets('running → band with progress, counts and instruction line', (
    tester,
  ) async {
    await _pump(
      tester,
      SequenceRunStateInfo(
        sequenceId: 's1',
        state: SequenceRunState.running,
        instructionsCompleted: 3,
        instructionsTotal: 12,
        currentInstructionDescription: 'Take Exposure',
        startedUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
      ),
    );
    expect(find.byKey(const Key('run-dashboard-band')), findsOneWidget);
    expect(find.text('3/12'), findsOneWidget);
    expect(find.textContaining('Take Exposure'), findsOneWidget);
    // S13 glides the bar to its fraction — settle the tween first.
    await tester.pump(const Duration(milliseconds: 500));
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.25, 0.001));
  });

  // #1911 — the same words as Plan's line in Simple's status card.
  for (final (what, planOf, line) in const [
    ("a light frame of the app's own plan, by its number, target and time left", 's1',
        '▶ Frame 4 of 30 · M 31 · 42 s left'),
    ("the rig's own text for a run the app has no plan of", 'other', '▶ Exposure 120 s LIGHT — 4/30'),
  ]) {
    testWidgets('the instruction line says $what', (tester) async {
      await _pump(
        tester,
        const SequenceRunStateInfo(
          sequenceId: 's1',
          state: SequenceRunState.running,
          currentInstructionDescription: 'Exposure 120 s LIGHT — 4/30',
          framesCaptured: 3,
        ),
        plan: SimpleRun(
          sequenceId: planOf,
          started: true,
          targets: const [
            SimpleTarget(
              name: 'M 31',
              steps: [
                FilterPlanStep(
                  filterName: 'L',
                  exposureSeconds: 120,
                  frameCount: 30,
                ),
              ],
            ),
          ],
        ),
        camera: CameraStatus.fromJson(const {
          'device_id': 'cam',
          'name': 'ASI2600MM',
          'state': 'connected',
          'runtime': {'state': 'exposing', 'exposure_progress_pct': 65},
        }),
      );
      // The camera is asked once the frame is known.
      await tester.pump();
      expect(find.text(line), findsOneWidget);
    });
  }

  testWidgets(
    'early in a run the header shows the daemon\'s remaining estimate '
    '(#1068)',
    (tester) async {
      await _pump(
        tester,
        SequenceRunStateInfo(
          sequenceId: 's1',
          state: SequenceRunState.running,
          instructionsCompleted: 1,
          instructionsTotal: 10,
          startedUtc: DateTime.now().toUtc().subtract(
            const Duration(minutes: 1),
          ),
          estimatedTotalSeconds: 1215,
          estimatedRemainingSeconds: 600,
        ),
      );
      expect(
        find.textContaining('~10:00 left'),
        findsOneWidget,
        reason:
            'the daemon figure is shown before the observed rate is trusted',
      );
    },
  );

  testWidgets('with no daemon estimate the header shows no remaining time', (
    tester,
  ) async {
    await _pump(
      tester,
      SequenceRunStateInfo(
        sequenceId: 's1',
        state: SequenceRunState.running,
        instructionsCompleted: 1,
        instructionsTotal: 10,
        startedUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      ),
    );
    expect(find.textContaining('left'), findsNothing);
  });

  testWidgets('needs-attention renders the urgent line', (tester) async {
    await _pump(
      tester,
      const SequenceRunStateInfo(
        state: SequenceRunState.pausedAwaitingUser,
        instructionsCompleted: 3,
        instructionsTotal: 12,
      ),
    );
    expect(find.textContaining('The rig needs you'), findsOneWidget);
  });

  testWidgets('#1298 a running run blocked on a manual filter swap asks for the filter',
      (tester) async {
    const run = SequenceRunStateInfo(
      state: SequenceRunState.running,
      instructionsCompleted: 3,
      instructionsTotal: 12,
      currentInstructionDescription: 'Switch Filter',
    );
    FilterWheelStatus wheel({int? pending}) => FilterWheelStatus(
          deviceId: 'ara-manual-filter-wheel',
          name: 'Manual filter wheel',
          connectionState: EquipmentConnectionState.connected,
          runtimeState: pending == null ? 'idle' : 'awaiting_user',
          currentSlot: 0,
          pendingSlot: pending,
          manual: true,
          slots: const [
            FilterSlot(position: 0, name: 'L', focusOffset: 0),
            FilterSlot(position: 1, name: 'Ha', focusOffset: 0),
          ],
        );
    await _pump(tester, run, wheel: wheel(pending: 1));
    await tester.pump(); // the wheel's async read lands a frame after the run's
    expect(find.text('The rig needs you — install the Ha filter'), findsOneWidget);

    // Swap confirmed: back to the ordinary running line. A fresh tree — a
    // ProviderScope keeps its first overrides across a re-pump.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, run, wheel: wheel());
    await tester.pump();
    expect(find.textContaining('The rig needs you'), findsNothing);
    expect(find.textContaining('Switch Filter'), findsOneWidget);
  });

  testWidgets('#1264 the tracking probe strip shows the ladder, then the ceiling', (tester) async {
    const running = SequenceRunStateInfo(runId: 'r1', state: SequenceRunState.running);
    await _pump(tester, running,
        probe: const TrackingProbeLive(ladder: [10, 30, 60], priorSeconds: 45, rungs: [
          TrackingProbeRung(exposureSeconds: 10, eccentricity: 0.2, fwhmPx: 2.0, stars: 120, usable: true, passed: true),
        ]));
    expect(find.text('Tracking probe · 1/3 rungs · prior 45 s'), findsOneWidget);
    expect(find.text('Tracking probe 10 s · ecc 0.20 · FWHM 2.0 px · pass'), findsOneWidget);

    // A fresh scope per case: a live ProviderScope keeps its first overrides.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, running,
        probe: const TrackingProbeLive(ladder: [10, 30], done: true, ceilingSeconds: 20, source: 'measured', rungs: [
          TrackingProbeRung(exposureSeconds: 10, usable: true, passed: true),
          TrackingProbeRung(exposureSeconds: 30, eccentricity: 0.7, usable: true, passed: false),
        ]));
    expect(find.text('Unguided ceiling 20 s (measured)'), findsOneWidget);
    expect(find.text('Tracking probe 30 s · ecc 0.70 · trailed'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, running);
    expect(find.textContaining('Tracking probe'), findsNothing, reason: 'guided rig: no strip');
  });

  testWidgets('#1363 the band survives being hidden and shown again in one session', (tester) async {
    // Second run of a session: the band hid while no run was active (the
    // StreamBuilder went away) and came back when the next run started, which
    // subscribed to the band's one-second ticker a second time. A
    // single-subscription ticker threw "Stream has already been listened to"
    // and took the Run tab down; a broadcast one carries on.
    SequenceRunStateInfo running(String id) => SequenceRunStateInfo(
          sequenceId: id,
          runId: 'r-$id',
          state: SequenceRunState.running,
          instructionsCompleted: 1,
          instructionsTotal: 7,
          currentInstructionDescription: 'Cooling camera to -10 °C',
          startedUtc: DateTime.now().toUtc(),
        );
    final runs = _MutableRunNotifier(running('first'));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sequenceRunStateProvider.overrideWith(() => runs),
          filterWheelProvider.overrideWith(() => _FakeWheel(null)),
          trackingProbeLiveProvider.overrideWith(() => _FixedProbe(null)),
        ],
        child: const MaterialApp(home: Scaffold(body: RunDashboardBand())),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('run-dashboard-band')), findsOneWidget);

    runs.set(const SequenceRunStateInfo(state: SequenceRunState.completed));
    await tester.pump();
    expect(find.byKey(const Key('run-dashboard-band')), findsNothing, reason: 'no active run: the band hides');

    runs.set(running('second'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull, reason: 'the ticker is subscribed a second time');
    expect(find.byKey(const Key('run-dashboard-band')), findsOneWidget);
    expect(find.textContaining('Cooling camera to -10 °C'), findsWidgets);
  });

  testWidgets('a run event that needs you has the exclamation mark of a fault, a run that started does not', (tester) async {
    for (final (kind, marks) in [(RunTickerKind.lifecycle, findsNothing), (RunTickerKind.attention, findsOneWidget)]) {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, const SequenceRunStateInfo(state: SequenceRunState.running),
          events: [RunTickerEvent(at: DateTime.utc(2026, 10, 4, 21), kind: kind, label: 'The event')]);
      final line = find.ancestor(of: find.text('The event'), matching: find.byType(Row)).first;
      expect(find.descendant(of: line, matching: find.byKey(StatusDot.faultMarkKey)), marks, reason: '$kind');
    }
  });
}

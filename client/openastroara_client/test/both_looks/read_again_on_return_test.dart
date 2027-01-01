import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/state/diagnostics/diagnostics_state.dart';
import 'package:openastroara/state/faults/faults_state.dart';
import 'package:openastroara/state/guider/guider_build_activity_state.dart';
import 'package:openastroara/state/imaging/last_frame_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _faults = '/api/v1/faults';
const _issues = '/api/v1/diagnostics/state';
const _newest = '/api/v1/frames/newest';
const _build = '/api/v1/equipment/guider/calibrationbuild';
const _run = '/api/v1/sequences/run/state';

Map<String, Object?> _page(List<Object?> items) => {
  'items': items,
  'has_more': false,
};

/// The app's clock for "tonight" stands at it: a night ends at noon, also when
/// the test runs just after that.
final _captured = DateTime.now().subtract(const Duration(seconds: 30));

String _ago(Duration d) =>
    DateTime.now().toUtc().subtract(d).toIso8601String();

/// What a rig says of itself before and after the app was away.
Map<String, Object?> _before() => {
  _faults: _page([
    {
      'id': 'f1',
      'equipment_type': 'focuser',
      'fault_type': 'disconnected',
      'detected_utc': _ago(const Duration(minutes: 20)),
    },
  ]),
  _issues: {
    'open_issues': [_issue('guide_rms', 'The guiding is rough')],
  },
  _newest: _frame('frame'),
  _build: {'running': 'defect_map'},
  _run: _runState('running'),
};

Map<String, Object?> _after() => {
  _faults: _page([
    {
      'id': 'f2',
      'equipment_type': 'rotator',
      'fault_type': 'disconnected',
      'detected_utc': _ago(const Duration(minutes: 1)),
    },
  ]),
  _issues: {
    'open_issues': [_issue('disk_low', 'The disk is nearly full')],
  },
  _newest: _frame('newer'),
  '/api/v1/frames/newer/preview': onePixel,
  _build: {'running': 'dark_library'},
  _run: _runState('paused'),
};

Map<String, Object?> _issue(String type, String words) => {
  'issue_type': type,
  'severity': 'yellow',
  'description': words,
  'detected_utc': _ago(const Duration(minutes: 5)),
};

Map<String, Object?> _frame(String id) => {
  'id': id,
  'frame_type': 'light',
  'filter_name': 'L',
  'exposure_seconds': 60,
  'captured_utc': _captured.toUtc().toIso8601String(),
};

Map<String, Object?> _runState(String state) => {
  'sequence_id': 'run',
  'run_id': 'r1',
  'state': state,
  'started_utc': _ago(const Duration(hours: 1)),
};

/// What the screens show of it.
Object _shown(ProviderContainer app) => {
  'faults': {...app.read(activeFaultsProvider).byDeviceType.keys},
  'issues': {...app.read(diagnosticsStateProvider).openTypes},
  'frame': app.read(lastCapturedFrameIdProvider),
  'builds': {
    for (final MapEntry(:key, :value)
        in app.read(guiderBuildActivityProvider).entries)
      key: value.phase,
  },
  'run': app.read(sequenceRunStateProvider).value?.state,
};

const _shownBefore = {
  'faults': {'focuser'},
  'issues': {'guide_rms'},
  'frame': 'frame',
  'builds': {CalibrationArtifact.defectMap: CalibrationBuildPhase.building},
  'run': SequenceRunState.running,
};

const _shownAfter = {
  'faults': {'rotator'},
  'issues': {'disk_low'},
  'frame': 'newer',
  'builds': {CalibrationArtifact.darkLibrary: CalibrationBuildPhase.building},
  'run': SequenceRunState.paused,
};

void _watchAll(ProviderContainer app) {
  app.read(selectedSequenceIdProvider.notifier).select('run');
  app
    ..listen(activeFaultsProvider, (_, _) {})
    ..listen(diagnosticsStateProvider, (_, _) {})
    ..listen(lastCapturedFrameIdProvider, (_, _) {})
    ..listen(guiderBuildActivityProvider, (_, _) {})
    ..listen(sequenceRunStateProvider, (_, _) {});
}

Future<ProviderContainer> _open(
  WidgetTester tester,
  Look look,
  FakeRig rig,
  RigLink link, {
  TargetPlatform? platform,
  Size? size,
}) async {
  final app = await showLook(
    tester,
    look,
    rig,
    socket: link.call,
    platform: platform,
    size: size,
    frame: false,
    clock: () => _captured,
  );
  _watchAll(app);
  await settle(tester);
  return app;
}

/// #2502, slice 3 — the app reads the rig once when its link or the app itself
/// comes back.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: a link that comes back with nothing sent again shows what a fresh start shows',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig(_before());
        final app = await _open(tester, look, rig, link);
        expect(_shown(app), _shownBefore);

        link.drop();
        await tester.pump(const Duration(seconds: 2));
        rig.answers.addAll(_after());
        link.comeBack();
        await tester.pump(const Duration(seconds: 15));
        await settle(tester);
        expect(_shown(app), _shownAfter);
        await closeLook(tester, app);

        final fresh = await _open(tester, look, FakeRig(_after()), RigLink());
        expect(_shown(fresh), _shownAfter);
        await closeLook(tester, fresh);
      },
    );
  }

  for (final (device, look, platform, size) in [
    ('a computer', Look.full, TargetPlatform.linux, null),
    ('a computer in Simple Mode', Look.simple, TargetPlatform.linux, null),
    ('a tablet', Look.simple, TargetPlatform.iOS, const Size(1180, 820)),
    ('a tablet held upright', Look.simple, TargetPlatform.iOS, const Size(820, 1180)),
    ('a phone', Look.phone, TargetPlatform.iOS, null),
  ]) {
    testWidgets('coming back to the app on $device reads the rig again', (
      tester,
    ) async {
      final rig = FakeRig(_before());
      final app = await _open(
        tester,
        look,
        rig,
        RigLink(),
        platform: platform,
        size: size,
      );
      expect(_shown(app), _shownBefore);
      rig.answers.addAll(_after());
      rig.told.clear();
      // A computer only leaves the front.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(_shown(app), _shownAfter);
      expect(
        rig.told.where((path) => !path.endsWith('/preview')),
        isEmpty,
        reason: 'a read again tells the rig to do nothing',
      );
      await closeLook(tester, app);
    });
  }

  testWidgets('Diagnostics opens with the issues that were open before the app was', (
    tester,
  ) async {
    final app = await _open(tester, Look.full, FakeRig(_before()), RigLink());
    expect(
      app.read(diagnosticsStateProvider).events.map((e) => e.message),
      ['The guiding is rough'],
    );
    await closeLook(tester, app);
  });
}

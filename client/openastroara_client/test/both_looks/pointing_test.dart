import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/equipment/mount_hold_state.dart';
import 'package:openastroara/state/imaging/capture_progress_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _verify = '/api/v1/platesolve/verify-position';
const _centre = '/api/v1/platesolve/center';
// The same route as a go-to, told apart by its `sync`.
const _sync = '/api/v1/equipment/telescope/slew';
const _busy = 'The main camera is busy: wait for its frame, or stop it.';

/// A solve 2.4′ from where the last go-to aimed.
const _off = {
  'success': true,
  'solved_ra_hours': 5.588,
  'solved_dec_degrees': -5.39,
  'intended_ra_hours': 5.59,
  'intended_dec_degrees': -5.4,
  'solved_to_intended_arcmin': 2.4,
  'solved_to_mount_arcmin': 0.5,
  'mount_epoch': 'J2000',
  'exposure_seconds': 2,
};

Map<String, Object?> _guider(String state) => {
  'device_id': 'd',
  'state': 'connected',
  'name': 'OpenAstro Guider',
  'runtime': {'state': state},
};

Map<String, Object?> _mount({bool home = false}) {
  final mount = FakeRig().answers['/api/v1/equipment/telescope'];
  final m = Map<String, Object?>.from(mount! as Map);
  m['runtime'] = {...m['runtime']! as Map, 'at_home': home};
  return m;
}

/// A plan at work that is not the sequence the user has open.
Map<String, Object?> _runs(String state) => {
  'items': [
    {'id': 'new', 'name': 'Tomorrow', 'created_utc': '2026-01-02T00:00:00Z'},
    {
      'id': 'run',
      'name': 'Horsehead',
      'created_utc': '2026-01-01T00:00:00Z',
      'current_run_state': state,
    },
  ],
  'has_more': false,
};

Future<(ProviderContainer, FakeRig)> _open(
  WidgetTester tester,
  Way way, {
  String runs = 'completed',
  String guider = 'idle',
  bool home = false,
}) async {
  final rig = FakeRig({
    '/api/v1/sequences': _runs(runs),
    '/api/v1/equipment/guider': _guider(guider),
    '/api/v1/equipment/telescope': _mount(home: home),
  });
  rig.replies[_verify] = _off;
  final shell = await showLook(tester, Look.full, rig);
  shell.read(selectedSequenceIdProvider.notifier).select('new');
  await settle(tester);
  expect(await follow(tester, Look.full, way), isNull);
  return (shell, rig);
}

Finder _key(String key) => find.byKey(Key(key));
bool _on(WidgetTester tester, String key) =>
    tester.widget<ButtonStyleButton>(_key(key)).onPressed != null;

Future<void> _press(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await settle(tester);
}

/// What Simple checks before it starts and how it checks pointing, in Full.
void main() {
  setUpAll(prepareLooks);

  const mountPage = Way(['tip:Mount'], shows: '#mount-check');
  const polar = Way(['Checklist', 'Polar align'], shows: '#polar-align-start');

  group('Full: pointing', () {
    testWidgets('Check says how far off the mount is; Center and Sync act on it', (
      tester,
    ) async {
      final (shell, rig) = await _open(tester, mountPage);
      expect(_key('mount-sync'), findsNothing);
      await _press(tester, 'mount-check');
      expect(rig.told, contains(_verify));
      expect(find.text('2.4′ from the last go-to'), findsOneWidget);
      expect(
        rig.told,
        isNot(anyOf(contains(_centre), contains(_sync))),
        reason: 'a check moves and writes nothing',
      );
      await _press(tester, 'mount-sync');
      expect(rig.sent[_sync], containsPair('sync', true));
      expect(_on(tester, 'mount-sync'), isFalse, reason: 'once per check');

      rig.replies[_centre] = {'job_id': 'j'};
      await _press(tester, 'mount-centre');
      expect(rig.told, contains(_centre));
      expect(find.text('Centering…'), findsOneWidget);
      expect(_on(tester, 'mount-check'), isFalse);
      await closeLook(tester, shell);
    });

    testWidgets('a nudge of the arrows drops the answer', (tester) async {
      final (shell, _) = await _open(tester, mountPage);
      await _press(tester, 'mount-check');
      expect(_key('mount-sync'), findsOneWidget);
      final arrow = find.byIcon(Icons.north);
      await tester.ensureVisible(arrow);
      final press = await tester.startGesture(tester.getCenter(arrow));
      await tester.pump(kMountTouchDelay);
      expect(_key('mount-sync'), findsNothing);
      await press.up();
      await settle(tester);
      await closeLook(tester, shell);
    });

    testWidgets('Sync waits while the guider guides', (tester) async {
      final (shell, _) = await _open(tester, mountPage, guider: 'guiding');
      await _press(tester, 'mount-check');
      expect(find.text('2.4′ from the last go-to'), findsOneWidget);
      expect(_key('mount-sync'), findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('Check waits for a plan that is not the one open', (
      tester,
    ) async {
      final (shell, _) = await _open(tester, mountPage, runs: 'paused');
      expect(_on(tester, 'mount-check'), isFalse);
      expect(find.text(_busy), findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('a centring that fails is told on whatever page shows', (
      tester,
    ) async {
      final (shell, rig) = await _open(tester, mountPage);
      rig.replies[_centre] = {'job_id': 'j'};
      rig.answers['/api/v1/jobs/j'] = {'job_id': 'j', 'state': 'running'};
      await _press(tester, 'mount-check');
      await _press(tester, 'mount-centre');
      shell.read(selectedSettingsPanelProvider.notifier).select('app.changelog');
      await settle(tester);
      expect(_key('mount-check'), findsNothing);
      rig.answers['/api/v1/jobs/j'] = {
        'job_id': 'j',
        'state': 'failed',
        'error_message': 'No stars in the frame',
      };
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text("Couldn't center: No stars in the frame"),
        findsOneWidget,
      );
      await closeLook(tester, shell);
    });
  });

  group('Full: the main camera busy', () {
    testWidgets('polar alignment waits for a frame of it', (tester) async {
      final (shell, rig) = await _open(tester, polar, home: true);
      expect(_on(tester, 'polar-align-start'), isTrue);
      shell
          .read(captureProgressProvider.notifier)
          .beginExposing(const Duration(minutes: 5));
      await tester.pump();
      expect(_on(tester, 'polar-align-start'), isFalse);
      expect(find.text(_busy), findsOneWidget);
      shell.read(captureProgressProvider.notifier).reset();
      await tester.pump();
      expect(_on(tester, 'polar-align-start'), isTrue);
      expect(rig.told, isEmpty);
      await closeLook(tester, shell);
    });

    testWidgets('polar alignment waits for a paused plan nobody opened', (
      tester,
    ) async {
      final (shell, _) = await _open(tester, polar, home: true, runs: 'paused');
      expect(_on(tester, 'polar-align-start'), isFalse);
      expect(find.text(_busy), findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('Guide waits and says why; Stop guiding never does', (
      tester,
    ) async {
      const live = Way(['Live'], shows: '#guide-toggle-button');
      final (shell, rig) = await _open(tester, live, runs: 'running');
      expect(_on(tester, 'guide-toggle-button'), isFalse);
      expect(find.byTooltip(_busy), findsOneWidget);
      rig.answers['/api/v1/equipment/guider'] = _guider('guiding');
      await tester.pump(const Duration(seconds: 12));
      await settle(tester);
      
      expect(find.text('Stop guiding'), findsOneWidget);
      expect(_on(tester, 'guide-toggle-button'), isTrue);
      await closeLook(tester, shell);
    });

    testWidgets('Guide starts under a plan that is paused', (tester) async {
      const live = Way(['Live'], shows: '#guide-toggle-button');
      final (shell, _) = await _open(tester, live, runs: 'paused');
      expect(_on(tester, 'guide-toggle-button'), isTrue);
      await closeLook(tester, shell);
    });
  });
}

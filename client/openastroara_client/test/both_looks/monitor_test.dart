import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/screens/library/image_library_screen.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart';
import 'package:openastroara/state/simple_monitor_state.dart';

import '../support/frame_events.dart';
import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _run = {
  'sequence_id': 'run',
  'run_id': 'r1',
  'state': 'running',
  'current_target_name': 'Horsehead Nebula',
  'frames_captured': 3,
};

/// A rig in the middle of the run "Horsehead".
FakeRig _busyRig() => FakeRig({
  '/api/v1/sequences': {
    'items': [
      {'id': 'run', 'name': 'Horsehead', 'current_run_state': 'running'},
      {'id': 'other', 'name': 'Rosette'},
    ],
    'has_more': false,
  },
  '/api/v1/sequences/run/state': _run,
});

/// Monitor is one page for both looks.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets("${look.title}: Monitor's charts fill under another page", (
      tester,
    ) async {
      final link = RigLink();
      final shell = await showLook(
        tester,
        look,
        _busyRig(),
        socket: link.call,
      );
      if (look != Look.full) await openPhoneMenu(tester);
      await tester.tap(
        look == Look.full
            ? find.text('Image Library')
            : find.byKey(const Key('simple-library')),
      );
      await settle(tester);
      expect(find.byType(ImageLibraryScreen), findsOneWidget);
      link.send('frame.complete', frameComplete('frame'));
      await settle(tester);
      expect(
        shell.read(monitorTrendsProvider).map((f) => f.hfr),
        [2.1],
      );
      await closeLook(tester, shell);
    });
  }

  testWidgets('Full: Monitor shows the run on the rig, though another sequence is open', (
    tester,
  ) async {
    final link = RigLink();
    final shell = await showLook(
      tester,
      Look.full,
      _busyRig(),
      socket: link.call,
    );
    shell.read(selectedSequenceIdProvider.notifier).select('other');
    await settle(tester);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['Monitor'], shows: '#simple-monitor'),
      ),
      isNull,
    );
    expect(find.textContaining('Horsehead Nebula'), findsWidgets);
    link.send('sequence.progress', {
      'sequence_id': 'run',
      'state': 'running',
      'current_target_name': 'Flame Nebula',
    });
    await settle(tester);
    expect(find.textContaining('Flame Nebula'), findsWidgets);
    link.send('frame.complete', frameComplete('frame'));
    await settle(tester);
    expect(shell.read(monitorTrendsProvider), hasLength(1));
    // It ends: its charts stay, though the open sequence has an older run.
    link.send('sequence.complete', {'sequence_id': 'run', 'state': 'completed'});
    await settle(tester);
    expect(shell.read(monitorTrendsProvider), hasLength(1));
    await closeLook(tester, shell);
  });

  testWidgets('Full: a held tile of Monitor opens the page that owns it', (
    tester,
  ) async {
    final shell = await showLook(tester, Look.full, FakeRig());
    for (final (tile, shows) in [
      ('flip', find.byKey(const Key('mount_tracking_switch'))),
      ('guider', find.byKey(const Key('guide-toggle-button'))),
      ('target', find.byTooltip('Go')),
      ('now', find.text('Plan tonight')),
    ]) {
      await tester.tap(find.text('Monitor').hitTestable());
      await settle(tester);
      await tester.longPress(find.byKey(Key('simple-monitor-$tile')));
      await settle(tester);
      expect(find.byKey(const Key('simple-monitor')), findsNothing);
      expect(shows.hitTestable(), findsWidgets, reason: tile);
    }
    await closeLook(tester, shell);
  });

  testWidgets('Full: the guider is read again while Monitor shows', (
    tester,
  ) async {
    final rig = FakeRig();
    final shell = await showLook(tester, Look.full, rig);
    await tester.tap(find.text('Monitor'));
    await settle(tester);
    rig.answers['/api/v1/equipment/guider'] = {
      'device_id': 'd',
      'state': 'connected',
      'name': 'OpenAstro Guider',
      'runtime': {'state': 'guiding', 'rms_total_arcsec': 1.87},
    };
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(find.textContaining('1.87'), findsWidgets);
    await closeLook(tester, shell);
  });

  testWidgets('Full: Monitor fits a laptop window whole', (tester) async {
    final shell = await showLook(tester, Look.full, _busyRig());
    tester.view.physicalSize = const Size(1280, 668);
    await settle(tester);
    expect(
      await follow(
        tester,
        Look.full,
        const Way(['Monitor'], shows: '#simple-monitor'),
      ),
      isNull,
    );
    final page = tester.getRect(find.byKey(const Key('simple-monitor')));
    final last = tester.getRect(find.byKey(const Key('simple-monitor-night')));
    expect(last.bottom, lessThanOrEqualTo(page.bottom));
    await closeLook(tester, shell);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/simple/simple_shell.dart';
import 'package:openastroara/state/simple_mode_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

/// The window after a stop of the mount, when the look changes under it (a
/// foldable phone that is closed): it can still be answered (#2491).

const _run = '/api/v1/sequences/run';

void main() {
  setUpAll(prepareLooks);

  Finder key(String name) => find.byKey(ValueKey(name)).hitTestable();

  Future<(ProviderContainer, FakeRig, RigLink)> stopped(
    WidgetTester tester, {
    bool pausedBefore = true,
  }) async {
    final link = RigLink();
    final rig = FakeRig();
    for (final path in ['$_run/resume', '$_run/skip-target', '$_run/stop']) {
      rig.replies[path] = {'operation_id': 'op'};
    }
    final shell = await showLook(
      tester,
      Look.full,
      rig,
      launch: true,
      socket: link.call,
    );
    link.send('telescope.slew_started');
    link.send('telescope.slew_aborted', {'reason': 'user_request'});
    const paused = {'sequence_id': 'run', 'state': 'paused'};
    if (pausedBefore) link.send('sequence.paused', paused);
    await settle(tester);
    expect(key('stop_modal_resume'), findsOneWidget);
    await shell.read(simpleModeProvider.notifier).set(true);
    await settle(tester);
    expect(find.byType(SimpleShell), findsOneWidget);
    if (!pausedBefore) link.send('sequence.paused', paused);
    await settle(tester);
    expect(rig.told, isEmpty, reason: 'only the person answers');
    return (shell, rig, link);
  }

  for (final (button, sent) in [
    ('stop_modal_resume', ['$_run/resume']),
    ('stop_modal_skip', ['$_run/skip-target', '$_run/resume']),
    ('stop_modal_end', ['$_run/stop']),
    ('stop_modal_close', <String>[]),
  ]) {
    for (final when in ['before', 'after']) {
      testWidgets(
        'the window of a stopped mount: $button works after a change of look, with the plan paused $when it',
        (tester) async {
          final (shell, rig, _) = await stopped(tester, pausedBefore: when == 'before');
          await tester.tap(key(button));
          await settle(tester);
          expect(tester.takeException(), isNull);
          expect(rig.told, sent);
          if (button != 'stop_modal_end' && sent.isNotEmpty) {
            expect(rig.sent[sent.last], {
              'recenter': button == 'stop_modal_resume',
              'refocus': false,
            });
          }
          expect(key('stop_modal_resume'), findsNothing);
          await closeLook(tester, shell);
        },
      );
    }
  }

  testWidgets(
    'the window of a stopped mount: a refused answer says why in the look on screen',
    (tester) async {
      final (shell, rig, _) = await stopped(tester);
      rig.refuse['$_run/resume'] = (409, 'The mount is still moving.');
      await tester.tap(key('stop_modal_resume'));
      await settle(tester);
      expect(
        find.textContaining('The mount is still moving.').hitTestable(),
        findsOneWidget,
      );
      await closeLook(tester, shell);
    },
  );

  testWidgets(
    'the window of a stopped mount: the position is checked after a change of look',
    (tester) async {
      final (shell, rig, _) = await stopped(tester);
      await tester.tap(key('stop_modal_verify'));
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(rig.told, [contains('verify')]);
      await closeLook(tester, shell);
    },
  );
}

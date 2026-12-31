import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/state/launch_gate_state.dart';
import 'package:openastroara/state/sequencer/sequence_list_state.dart' show selectedSequenceIdProvider;
import 'package:openastroara/state/settings/settings_nav.dart' show kOptionsTabIndex, selectedSettingsPanelProvider;
import 'package:openastroara/widgets/emergency_stop_button.dart';
import 'package:openastroara/widgets/sequencer/sequence_editor_tree.dart';
import 'package:openastroara/widgets/sequencer/sequencer_toolbar.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _abort = '/api/v1/equipment/telescope/abort';

/// A mount that moves can be stopped, and one that rests is not asked to stop,
/// also when the app cannot read what is in the rig's slew events.
void main() {
  setUpAll(prepareLooks);

  testWidgets('Standard: while the mount slews, Space on the Sequence tab stops it and leaves the running plan alone (#2465)', (tester) async {
    const pause = '/api/v1/sequences/run/pause';
    final link = RigLink();
    final rig = FakeRig({
      '/api/v1/sequences/run/state': {'sequence_id': 'run', 'state': 'running'},
    });
    final shell = await showLook(tester, Look.full, rig, socket: link.call);
    shell.read(selectedSequenceIdProvider.notifier).select('run');
    await settle(tester);
    final row = find.descendant(of: find.byType(SequenceEditorTree), matching: find.text('Ha'));
    Future<List<String>> space() async {
      rig.told.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await settle(tester);
      return [...rig.told.where((p) => p == pause || p == _abort)];
    }

    // The tab itself has the keyboard, then a row of the plan.
    final tab = Focus.of(tester.element(find.byType(SequencerToolbar)));
    for (final (at, still) in [(tab, [pause]), (Focus.of(tester.element(row)), <String>[])]) {
      at.requestFocus();
      await settle(tester);
      expect(await space(), still, reason: 'the mount rests');
      link.send('telescope.slew_started');
      await settle(tester);
      expect(await space(), [_abort]);
      link.send('telescope.slew_complete');
      await settle(tester);
    }
    await closeLook(tester, shell);
  });

  for (final look in Look.values) {
    testWidgets('${look.title}: a slew event that cannot be read still opens and ends the stop of a moving mount', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      // Standard's button over every tab; Simple has its own Stop, always out.
      final button = find.byKey(const ValueKey('stop_mount_button')).hitTestable();
      Future<int> stops() async {
        rig.told.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(tester);
        return rig.told.where((p) => p == _abort).length;
      }

      expect(await stops(), 0, reason: 'nothing moves');
      for (final broken in [
        const <String, Object?>{},
        const {'target_ra_hours': '9.92', 'final_ra_hours': true, 'duration_seconds': 'long'},
      ]) {
        link.send('telescope.slew_started', broken);
        await settle(tester);
        expect(button, look == Look.full ? findsOneWidget : findsNothing);
        expect(find.byType(EmergencyStopButton).hitTestable(), findsOneWidget);
        expect(await stops(), 1, reason: 'Space stops it');
        link.send('telescope.slew_complete', broken);
        await settle(tester);
        expect(button, findsNothing);
        expect(await stops(), 0, reason: 'nothing moves any more');
      }
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a space typed in a field leaves a moving mount alone, and Space stops it once the field is left', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call, tab: kOptionsTabIndex);
      Future<int> stops() async {
        rig.told.clear();
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await settle(tester);
        return rig.told.where((p) => p == _abort).length;
      }

      if (look == Look.full) {
        shell.read(selectedSettingsPanelProvider.notifier).select('safety.site');
      } else {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      }
      await settle(tester);
      await tester.tap(find.byType(EditableText).hitTestable().first);
      link.send('telescope.slew_started');
      await settle(tester);
      expect(await stops(), 0, reason: 'typed');
      // As a click beside the field does.
      FocusManager.instance.primaryFocus!.unfocus();
      await settle(tester);
      expect(await stops(), 1);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: no key under the flip alert sends the rig anything, also while the mount slews', (tester) async {
      final link = RigLink();
      final rig = FakeRig();
      final shell = await showLook(tester, look, rig, socket: link.call);
      shell.read(profileGatePassedProvider.notifier).pass();
      await settle(tester);
      link.send('telescope.slew_started');
      link.send('sequence.progress', const {
        'sequence_id': 'seq-1',
        'run_id': 'run-1',
        'state': 'running',
        'reason_code': 'meridian',
        'meridian_wait_seconds_left': 636,
        'meridian_flip_unconfirmed': true,
      });
      await settle(tester);
      expect(find.byKey(const Key('flip-alert-stop')).hitTestable(), findsOneWidget);
      rig.told.clear();
      for (final key in [
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.space,
      ]) {
        await tester.sendKeyEvent(key);
        await settle(tester);
      }
      expect(rig.told, isEmpty);
      expect(find.byKey(const Key('flip-alert-stop')).hitTestable(), findsOneWidget);
      await closeLook(tester, shell);
    });
  }
}

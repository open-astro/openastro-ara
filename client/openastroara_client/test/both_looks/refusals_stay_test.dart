import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/widgets/focus/guide_focus_card.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// What the rig refused is still there to read after the next status checks
/// (#2491).

const _focus = '/api/v1/equipment/guider/focus';
const _state = '/api/v1/sequences/run/state';
const _resume = '/api/v1/sequences/run/resume';
const _guider = '/api/v1/equipment/guider';
const _capOff = '$_guider/guide-darks/cap-off';
const _why = 'The guider does not answer.';

Map<String, Object?> _cap(String? cap) => {
  ...rigAnswers()[_guider]! as Map<String, Object?>,
  'runtime': {'state': 'stopped', 'guide_scope_cap': cap},
};

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: a refused Stop of the guide camera says why until the page is closed',
      (tester) async {
        final full = look == Look.full;
        final rig = FakeRig({
          _focus: {'active': true, 'state': 'running', 'seq': 1},
        })..refuse['$_focus/stop'] = (409, _why);
        final shell = await showLook(tester, look, rig);
        // A loop that runs is what the page opens on.
        final way = full
            ? const Way(['Checklist', 'Smart Focus'], shows: 'Main telescope')
            : const Way(['section:focus'], shows: '#simple-guide-exposure-2');
        expect(await follow(tester, look, way), isNull);
        if (full) {
          await tester.tap(find.text('Guide camera').hitTestable());
          await settle(tester);
        }
        final why = find.textContaining(_why);
        final stop = full
            ? find.descendant(
                of: find.byType(GuideFocusCard),
                matching: find.text('Stop'),
              )
            : find.byKey(const Key('simple-shutter'));
        await tester.tap(stop.hitTestable());
        await settle(tester);
        expect(rig.told, ['$_focus/stop']);
        expect(why, findsOneWidget);
        final asked = rig.asked.where((p) => p == _focus).length;
        await tester.pump(const Duration(seconds: 6));
        await settle(tester);
        expect(rig.asked.where((p) => p == _focus).length, greaterThan(asked));
        expect(why, findsOneWidget);
        if (look == Look.phone) {
          tester.view.physicalSize = const Size(844, 390);
          await settle(tester);
          expect(why, findsOneWidget, reason: 'also on a phone that is turned');
          tester.view.physicalSize = look.size;
          await settle(tester);
          expect(why, findsOneWidget);
        }
        if (full) {
          await tester.tap(find.text('Guiding').hitTestable().first);
          await settle(tester);
          expect(why, findsNothing);
          await tester.tap(find.text('Smart Focus').hitTestable().first);
        } else {
          const guide = Way(['section:guide'], shows: '#simple-guide-panel');
          expect(await follow(tester, look, guide), isNull);
          expect(why, findsNothing);
          expect(await follow(tester, look, way), isNull);
        }
        await settle(tester);
        expect(why, findsNothing, reason: 'the page is opened anew');
        await closeLook(tester, shell);
      },
    );

    // The run has a picture of the telescope's cap to take: no target, so there
    // is nothing to center on again.
    testWidgets(
      '${look.title}: a refused Resume of a run that waits for the lens cap asks again, over the reason',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig({
          _state: {
            'sequence_id': 'run',
            'state': 'pausedawaitinguser',
            'current_block_name': kCalibrationBlockName,
            'current_instruction_description': 'Put the lens cap on.',
          },
        })..refuse[_resume] = (409, 'The mount is still moving.');
        final shell = await showLook(tester, look, rig, socket: link.call);
        link.send('sequence.paused', {
          'sequence_id': 'run',
          'state': 'pausedawaitinguser',
        });
        await settle(tester);
        final ask = find.textContaining('Put the lens cap on.').hitTestable();
        final resume = find.text('Resume').hitTestable();
        for (var i = 1; i <= 2; i++) {
          expect(ask, findsOneWidget);
          await tester.tap(resume.last);
          await settle(tester);
          expect(rig.told, List.filled(i, _resume));
          expect(rig.sent[_resume], {'recenter': false, 'refocus': false});
          expect(
            find.textContaining('The mount is still moving.').hitTestable(),
            findsWidgets,
          );
        }
        expect(ask, findsOneWidget, reason: 'the run still waits');
        rig.refuse.clear();
        await tester.tap(resume.last);
        link.send('sequence.resumed', {
          'sequence_id': 'run',
          'state': 'running',
        });
        await settle(tester);
        expect(ask, findsNothing);
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: a refused answer about the cap on the guide scope asks again, over the reason',
      (tester) async {
        final rig = FakeRig({_guider: _cap('still_on')})
          ..refuse[_capOff] = (409, _why);
        final shell = await showLook(tester, look, rig);
        final ask = find
            .textContaining('Is the cap still on the guide scope?')
            .hitTestable();
        final off = find.text('The cap is off').hitTestable();
        expect(ask, findsOneWidget);
        await tester.tap(off);
        await settle(tester);
        expect(rig.told, [_capOff]);
        expect(find.textContaining(_why).hitTestable(), findsWidgets);
        expect(ask, findsOneWidget);
        rig.refuse.clear();
        rig.answers[_guider] = _cap(null);
        await tester.tap(off);
        await settle(tester);
        expect(ask, findsNothing);
        await closeLook(tester, shell);
      },
    );
  }
}

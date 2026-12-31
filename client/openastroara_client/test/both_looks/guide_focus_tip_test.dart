import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/state/simple_messages_state.dart';

import 'fake_rig.dart';
import 'looks.dart';

const _assistant = '/api/v1/equipment/guider/live/assistant';
const _tip =
    "Guide camera looks out of focus: adjust the guide scope's focus for smaller stars."
    ' Polar alignment could be better: run Polar Align for steadier guiding.';

/// A finished Guiding Assistant run whose guide star was wide.
Map<String, Object?> _done() => {
  _assistant: {
    'connected': true,
    'state': 'done',
    'samples': 60,
    'ra_rms_px': 0.4,
    'recommendations': {
      'min_move_ra_px': 0.2,
      'messages': [
        {'id': 'RAMinMove', 'text': 'Try setting RA min-move to 0.20'},
        {
          'id': 'StarHFD',
          'text': 'Consider trying to improve focus on the guide camera',
        },
        {
          'id': 'PA',
          'text': 'Polar alignment error > 5 arc-min; that could probably be improved.',
        },
      ],
    },
  },
};

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets(
      '${look.title}: a Guiding Assistant run that says to focus the guide scope tells the user once, as a tip',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig(_done());
        final shell = await showLook(tester, look, rig, socket: link.call);
        expect(
          find.text(_tip),
          findsNothing,
          reason: 'an old run says nothing',
        );

        link.send('guider.event', {
          'kind': 'guiding_assistant_progress',
          'state': 'measuring',
        });
        await settle(tester);
        expect(
          find.text(_tip),
          findsNothing,
          reason: 'not before the run ends',
        );

        link.send('guider.event', {
          'kind': 'guiding_assistant_done',
          'state': 'failed',
          'error': 'star lost',
        });
        await settle(tester);
        expect(
          find.text(_tip),
          findsNothing,
          reason: 'a failed run tells no tip',
        );

        final told = rig.told.length;
        link.send('guider.event', {
          'kind': 'guiding_assistant_done',
          'state': 'done',
        });
        await settle(tester);
        expect(
          find.text(_tip),
          findsOneWidget,
          reason: 'one notice for the run',
        );
        expect(
          rig.told.skip(told),
          isEmpty,
          reason: 'a tip pauses and stops nothing',
        );
        if (look != Look.full) {
          expect(
            [for (final m in shell.read(simpleMessagesProvider)) m.kind],
            [SimpleMessageKind.result],
            reason: 'a tip, not a warning or an error',
          );
        }
        await closeLook(tester, shell);
      },
    );

    testWidgets(
      '${look.title}: guiding that measures much more than Polar Align said gives both numbers',
      (tester) async {
        final link = RigLink();
        final rig = FakeRig({
          _assistant: {
            'connected': true,
            'state': 'done',
            'polar_align_error_arcmin': 18.6,
            'polar_align_error_is_lower_bound': true,
            'recommendations': {
              'messages': [
                {'id': 'PA', 'text': 'Polar alignment error > 5 arc-min'},
              ],
            },
          },
          '/api/v1/equipment/polaralign/status': {
            'state': 'checked',
            'check_result': {
              'altitude_error_arcmin': 4.0,
              'azimuth_error_arcmin': 2.1,
              'total_error_arcmin': 4.5,
              'verdict': 'good',
            },
          },
        });
        final shell = await showLook(tester, look, rig, socket: link.call);

        link.send('guider.event', {'kind': 'guiding_assistant_done', 'state': 'done'});
        await settle(tester);

        expect(
          find.textContaining('a polar error of at least 18.6′, but Polar Align said 4.5′'),
          findsOneWidget,
        );
        await closeLook(tester, shell);
      },
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A Smart Focus run in progress, as the rig answers for it.
Map<String, Object?> _smartRun({required int done, required int total, required int listed}) => {
  '/api/v1/autofocus/state': {
    'state': 'running',
    'mode': 'smart',
    'phase': 'smart',
    'trigger': 'sequence',
    'total_steps': total,
    'completed_steps': done,
    'probes': [
      for (var i = 0; i < listed; i++)
        {'index': i + 1, 'phase': 'smart', 'position': 10000 + (i % 3) * 200, 'hfr': 1.5, 'stars': 40, 'kept': true},
    ],
  },
};

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets("${look.title}: Smart Focus shows the rig's own shot count, not the number of dots", (tester) async {
      // Six dots against a total of five read "shot 6 of 5" (2026-12-22).
      final rig = FakeRig(_smartRun(done: 5, total: 5, listed: 6));
      final shell = await showLook(tester, look, rig);
      if (look == Look.full) {
        expect(await follow(tester, look, const Way(['Checklist', 'Smart Focus'], shows: 'Smart Focus — shot 5 of 5')), isNull);
      }
      expect(find.textContaining('shot 5 of 5'), findsOneWidget);
      expect(find.textContaining('shot 6'), findsNothing);

      // Shots taken again make the run longer; the total says so.
      rig.answers.addAll(_smartRun(done: 6, total: 7, listed: 6));
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(find.textContaining('shot 6 of 7'), findsOneWidget);
      await closeLook(tester, shell);
    });
  }
}

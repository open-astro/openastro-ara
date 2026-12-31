import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _status = '/api/v1/equipment/polaralign/status';

/// Polar Align opened on what the rig says.
Future<ProviderContainer> _open(WidgetTester tester, Look look, Map<String, Object?> status) async {
  final rig = FakeRig({_status: status, '/api/v1/equipment/polaralign/frame.jpg': onePixel});
  final shell = await showLook(tester, look, rig);
  final shows = status['state'] == 'checked' ? '#polar-align-verdict' : '#${look == Look.full ? 'polar-align-done' : 'simple-polar-done'}';
  final way = switch (look) {
    Look.full => Way(['Checklist', 'Polar align'], shows: shows),
    _ => Way(['section:polarAlign'], shows: shows),
  };
  expect(await follow(tester, look, way), isNull);
  await settle(tester);
  return shell;
}

/// A check (#2519): 8′ by itself, with an uncertainty that would still read Good.
Map<String, Object?> _checked({required bool moves}) => {
  'state': 'checked',
  'stage': 'verify',
  'current_error_arcmin': 8.0,
  'measurement_camera_moves': moves,
  'check_result': {
    'altitude_error_arcmin': 1.0,
    'azimuth_error_arcmin': 7.9,
    'total_error_arcmin': 8.0,
    'total_sigma_arcmin': 0.5,
    'verdict': moves ? 'not_rated' : 'good',
    'camera_moves': moves,
  },
  'precision': {
    'count': 3,
    'done': 3,
    'measurements': <Object?>[],
    'mean_total_arcmin': 8.0,
    'spread_total_arcmin': 0.05,
    'stated_sigma_arcmin': 0.12,
    'finished_utc': '2026-12-31T01:48:37Z',
    'camera_moves': moves,
  },
  'drift_check': {
    'error_arcmin': 18.6,
    'lower_bound': true,
    'agreement': 'drift_higher',
    'compared_error_arcmin': 8.0,
    'after_alignment': true,
  },
};

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    testWidgets('${look.title}: a result whose guide scope moved is not rated and says what to tighten', (tester) async {
      final shell = await _open(tester, look, _checked(moves: true));

      expect(find.text('Not rated'), findsOneWidget);
      expect(find.text('Good'), findsNothing);
      expect(find.textContaining('The guide scope or the camera moves while the mount turns'), findsOneWidget);
      expect(find.textContaining('do not prove that they are right'), findsOneWidget);
      expect(find.textContaining('was honest'), findsNothing);
      expect(tester.takeException(), isNull);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a result of a tight guide scope is rated as before', (tester) async {
      final shell = await _open(tester, look, _checked(moves: false));

      expect(find.text('Good'), findsOneWidget);
      expect(find.text('Not rated'), findsNothing);
      expect(find.textContaining('was honest'), findsOneWidget);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: a drift that reads much more does not tell the person to trust Polar Align', (tester) async {
      final shell = await _open(tester, look, _checked(moves: false));

      expect(find.textContaining('at least 18.6′'), findsOneWidget);
      expect(find.textContaining('much more than the 8.0′ of Polar Align'), findsOneWidget);
      expect(find.textContaining('measures the axis directly'), findsNothing);
      await closeLook(tester, shell);
    });

    testWidgets('${look.title}: the live numbers of a guide scope that moved say that they are rough', (tester) async {
      final shell = await _open(tester, look, {
        'state': 'adjusting',
        'stage': 'align',
        'current_error_arcmin': 6.0,
        'azimuth_adjustment_arcmin': 6.0,
        'altitude_adjustment_arcmin': 0.0,
        'current_sigma_arcmin': 4.2,
        'measurement_camera_moves': true,
      });

      expect(find.textContaining('so these numbers are only rough'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(Key(look == Look.full ? 'polar-align-done' : 'simple-polar-done')),
        findsOneWidget,
        reason: 'Done stays the person\'s own call',
      );
      await closeLook(tester, shell);
    });
  }
}

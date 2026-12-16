import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Key;
import 'package:openastroara/features/feature_list.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/simple_messages_state.dart';
import 'package:openastroara/state/sky_atlas/planetarium_selection_state.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

Map<String, Object?> _night(String id, String target, String filter) => {
  'id': id,
  'target_name': target,
  'session_start_utc': '2026-10-04T22:00:00Z',
  'session_end_utc': '2026-10-05T04:00:00Z',
  'light_frame_count': 20,
  'filters_used': [
    {'filter_name': filter, 'light_frame_count': 20},
  ],
};

FakeRig _rig({String target = 'Horsehead'}) {
  final base = rigAnswers();
  final sessions = base['/api/v1/sessions']! as Map<String, Object?>;
  final night = (sessions['items']! as List).single as Map<String, Object?>;
  return FakeRig({
    '/api/v1/sessions': {
      ...sessions,
      'items': [
        {...night, 'target_name': target},
      ],
    },
    // The newest night is another one; the Library's is not on the first page.
    '/api/v1/calibration/sessions': {
      'items': [_night('tonight', 'M 42', 'Ha')],
      'has_more': true,
      'next_cursor': 'more',
    },
    '/api/v1/calibration/sessions/night': _night('night', target, 'OIII'),
  });
}

/// The Library's two buttons and the mount's "Open optics" stay in Simple.
void main() {
  setUpAll(prepareLooks);

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: Capture Calibration Frames opens Calibration on that night', (tester) async {
      final c = await showLook(tester, look, _rig());
      expect(
        await follow(
          tester,
          look,
          const Way([
            '#simple-library',
            'tip:Session actions',
            'Capture Calibration Frames',
          ], shows: 'Filters of Oct 4 · Horsehead'),
        ),
        isNull,
      );
      expect(find.text('OIII'), findsOneWidget);
      expect(find.text('Ha'), findsNothing, reason: "not tonight's");
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Resume Target plans the same target again and queues nothing', (tester) async {
      final rig = _rig();
      final c = await showLook(tester, look, rig);
      expect(
        await follow(
          tester,
          look,
          const Way(['#simple-library', 'tip:Session actions', 'Resume Target'], shows: '#simple-run-target-card'),
        ),
        isNull,
      );
      final at = c.read(planetariumSelectionProvider)!;
      expect(at.raJ2000Hours, closeTo(5.68, 0.05));
      expect(at.decJ2000Deg, closeTo(-2.46, 0.1));
      expect(rig.told.where((p) => p.startsWith('/api/v1/sequences')), isEmpty);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Open optics shows the telescope on the Rig page', (tester) async {
      final c = await showLook(tester, look, _rig());
      c.read(selectedSettingsPanelProvider.notifier).select('img.optics');
      c.read(selectedTabIndexProvider.notifier).select(kOptionsTabIndex);
      await settle(tester);
      expect(find.byKey(const Key('simple-rig-aperture')).hitTestable(), findsOneWidget);
      await closeLook(tester, c);
    });
  }

  testWidgets('Simple: Resume Target of an unknown name says so instead of planning the wrong place', (tester) async {
    final c = await showLook(tester, Look.simple, _rig(target: 'Backyard tile 7'));
    await follow(
      tester,
      Look.simple,
      const Way(['#simple-library', 'tip:Session actions', 'Resume Target'], shows: '#simple-library'),
    );
    expect(c.read(planetariumSelectionProvider), isNull);
    expect(c.read(simpleMessagesProvider).last.title, contains('does not know where Backyard tile 7 is'));
    await closeLook(tester, c);
  });
}

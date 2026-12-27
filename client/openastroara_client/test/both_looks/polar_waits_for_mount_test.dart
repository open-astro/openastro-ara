import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

// #2067 — a mount that has just connected is not moved at once: Polar Align
// waits, and says why in both looks.

const _polar = '/api/v1/equipment/polaralign';
const _why = 'The mount has just connected. Waiting half a minute before it moves…';

void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    final way = look != Look.full
        ? const Way(['section:polarAlign'], shows: '#polar-align-home')
        : const Way(['Checklist', 'Polar align'], shows: '#polar-align-home');

    testWidgets('${look.title}: Polar Align says that it waits for a mount that has just connected, until it goes on', (tester) async {
      final link = RigLink();
      final rig = FakeRig({'$_polar/status': {'state': 'idle'}, '$_polar/frame.jpg': onePixel});
      final c = await showLook(tester, look, rig, socket: link.call);
      expect(await follow(tester, look, way), isNull);

      void stage(bool waits) => link.send('polar_align.stage', {
        'stage': 'align', 'state': 'seeding', 'check_solves_done': 0, 'check_solves_total': 3, 'waiting_for_mount': waits,
      });
      link.send('polar_align.started', {'state': 'seeding', 'stage': 'align', 'camera': 'guide'});
      await settle(tester);
      expect(find.text(_why), findsNothing);
      stage(true);
      await settle(tester);
      expect(find.text(_why), findsOneWidget);
      stage(false);
      await settle(tester);
      expect(find.text(_why), findsNothing);
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: an app opened during the wait for the mount says so too', (tester) async {
      final rig = FakeRig({
        '$_polar/status': {'state': 'seeding', 'stage': 'align', 'camera': 'guide', 'waiting_for_mount': true},
        '$_polar/frame.jpg': onePixel,
      });
      final c = await showLook(tester, look, rig);
      expect(await follow(tester, look, Way(way.presses, shows: _why)), isNull);
      expect(find.text(_why), findsOneWidget);
      await closeLook(tester, c);
    });
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Key;
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

const _focuser = '/api/v1/equipment/focuser';

/// A rig whose focuser is [state], a known device either way.
FakeRig _rig(String state) => FakeRig({
  _focuser: {'device_id': 'd', 'state': state, 'name': 'EAF'},
});

/// Simple's Devices list: a way out of a connect that hangs, Remove for a
/// replaced device, and whether the rig connects it when it starts.
void main() {
  setUpAll(prepareLooks);

  const devices = ['tip:Settings', '#simple-menu-nav-Devices'];

  for (final look in [Look.simple, Look.phone]) {
    testWidgets('${look.title}: a device that is connecting can be cancelled', (tester) async {
      final rig = _rig('connecting');
      final c = await showLook(tester, look, rig);
      expect(
        await follow(tester, look, const Way(devices, shows: '#simple-gear-focuser-cancel')),
        isNull,
      );
      await tester.tap(find.byKey(const Key('simple-gear-focuser-cancel')));
      await settle(tester);
      expect(rig.told, contains('$_focuser/disconnect'));
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Remove asks first, then the rig forgets the device', (tester) async {
      final rig = _rig('disconnected');
      final c = await showLook(tester, look, rig);
      const ask = [...devices, '#simple-gear-focuser-more', '#simple-gear-focuser-remove'];
      expect(await follow(tester, look, const Way(ask, shows: '#simple-gear-focuser-remove-confirm')), isNull);
      expect(find.textContaining('Remove EAF?'), findsOneWidget);
      expect(rig.told, isNot(contains(_focuser)), reason: 'asked, not removed');
      await tester.tap(find.byKey(const Key('simple-gear-focuser-remove-confirm')));
      await settle(tester);
      expect(rig.told, contains(_focuser));
      await closeLook(tester, c);
    });

    testWidgets('${look.title}: Connect at start is kept on the rig, for a connected device too', (tester) async {
      final rig = FakeRig();
      final c = await showLook(tester, look, rig);
      const more = [...devices, '#simple-gear-camera-more'];
      expect(await follow(tester, look, const Way(more, shows: '#simple-gear-camera-at-start-off')), isNull);
      expect(find.byKey(const Key('simple-gear-camera-remove')), findsNothing, reason: 'connected: nothing to remove');
      // The one not chosen now is the one that changes it.
      for (final side in ['off', 'on']) {
        await tester.tap(find.byKey(Key('simple-gear-camera-at-start-$side')));
        await settle(tester);
      }
      expect(rig.told, contains('/api/v1/profile/equipment-connection'));
      await closeLook(tester, c);
    });
  }
}

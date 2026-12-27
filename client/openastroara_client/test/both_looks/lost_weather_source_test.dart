import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/features/feature_list.dart';

import 'fake_rig.dart';
import 'looks.dart';
import 'way_in.dart';

/// A safety monitor or a weather station that is lost after a bad reading holds
/// the plan, and Ara says "To go on without it, disconnect it" (#1901): both looks
/// offer that for a device in error. Another lost device needs no such way.
void main() {
  setUpAll(prepareLooks);

  for (final look in Look.values) {
    group(look.title, () {
      testWidgets('a lost safety monitor or weather station can be disconnected', (tester) async {
        for (final (path, row, offered) in [
          ('safetymonitor', 'safety', true),
          ('observingconditions', 'weather', true),
          ('focuser', 'focuser', false),
        ]) {
          final device = '/api/v1/equipment/$path';
          final rig = FakeRig({
            device: {...rigAnswers()[device]! as Map<String, Object?>, 'state': 'error'},
          });
          final shell = await showLook(tester, look, rig);
          // Standard says at once that it did not connect: Devices there opens its page.
          final (way, remove, disconnect) = look == Look.full
              ? (['Devices'], 'tip:Remove this', find.byTooltip('Disconnect'))
              : (
                  ['tip:Settings', '#simple-menu-nav-Devices', '#simple-gear-$row-more'],
                  '#simple-gear-$row-remove',
                  find.byKey(Key('simple-gear-$row-disconnect')),
                );
          expect(await follow(tester, look, Way(way, shows: remove)), isNull, reason: path);
          expect(disconnect, offered ? findsOneWidget : findsNothing, reason: path);
          if (offered) {
            await tester.ensureVisible(disconnect);
            await settle(tester);
            await tester.tap(disconnect);
            await settle(tester);
            expect(rig.told, contains('$device/disconnect'));
          }
          await closeLook(tester, shell);
        }
      });
    });
  }
}

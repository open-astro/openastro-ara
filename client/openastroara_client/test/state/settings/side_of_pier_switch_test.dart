import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';

import '../../support/fake_section_rig.dart';
import '../../support/settings_values.dart';

/// #1589 — "Use telescope side of pier" rides the rig's safety section: read
/// as the rig has it, saved whole with If-Match, and never made up by the
/// client (a profile without the key reads on in the daemon, not here).
void main() {
  const key = 'meridian_use_side_of_pier';

  Map<String, Object?> rigSafety([Map<String, Object?> change = const {}]) => {
    ...rigDefaults['safety']!,
    ...change,
  };

  test('the side of pier switch reads off as the rig has it, and a Save of another field sends it back off', () async {
    final rig = FakeSectionRig({
      'safety': rigSafety({key: false}),
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(safetyPoliciesProvider.notifier);
    expect(await n.load(rig.api()), isTrue);
    expect(
      c.read(safetyPoliciesProvider).value!.meridianUseSideOfPier,
      isFalse,
    );

    n.setMeridianPauseMin(7);
    await n.save(rig.api());

    final body = rig.puts.single.body as Map;
    expect(body[key], isFalse, reason: "the rig's value, not a client default");
    expect(body['meridian_pause_min'], 7);
  });

  test(
    'turning the side of pier switch off is saved over the rig copy',
    () async {
      final rig = FakeSectionRig({
        'safety': rigSafety({key: true}),
      });
      final c = ProviderContainer();
      addTearDown(c.dispose);
      final n = c.read(safetyPoliciesProvider.notifier);
      expect(await n.load(rig.api()), isTrue);
      expect(
        c.read(safetyPoliciesProvider).value!.meridianUseSideOfPier,
        isTrue,
      );

      n.setMeridianUseSideOfPier(false);
      expect(
        c.read(safetyPoliciesProvider).value!.meridianUseSideOfPier,
        isFalse,
      );
      await n.save(rig.api());

      expect((rig.puts.single.body as Map)[key], isFalse);
      expect(
        rig.puts.single.ifMatch,
        isNotNull,
        reason: 'saved over the rig copy',
      );
    },
  );

  test('turning the side of pier switch back on is saved over a rig copy that has it off', () async {
    final rig = FakeSectionRig({
      'safety': rigSafety({key: false}),
    });
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(safetyPoliciesProvider.notifier);
    expect(await n.load(rig.api()), isTrue);

    n.setMeridianUseSideOfPier(true);
    expect(c.read(safetyPoliciesProvider).value!.meridianUseSideOfPier, isTrue);
    await n.save(rig.api());

    expect((rig.puts.single.body as Map)[key], isTrue);
  });

  test('a rig reply without the side of pier switch fails the load and Save sends no PUT', () async {
    final rig = FakeSectionRig({'safety': rigSafety()..remove(key)});
    final c = ProviderContainer();
    addTearDown(c.dispose);

    expect(
      await c.read(safetyPoliciesProvider.notifier).load(rig.api()),
      isFalse,
    );
    expect(c.read(safetyPoliciesProvider).value, isNull);
    await expectLater(
      c.read(safetyPoliciesProvider.notifier).save(rig.api()),
      throwsA(anything),
    );
    expect(rig.puts, isEmpty);
  });

  test('the side of pier switch round-trips the wire as on and as off', () {
    for (final on in [true, false]) {
      final json = ProfileApi.safetyPoliciesToJson(
        TestSafetyPolicies(meridianUseSideOfPier: on),
      );
      expect(json[key], on);
      expect(ProfileApi.safetyPoliciesFromJson(json).meridianUseSideOfPier, on);
    }
  });

  test('the side of pier key is modeled, not passed through', () {
    final read = ProfileApi.safetyPoliciesFromJson(rigSafety({key: false}));
    expect(read.meridianUseSideOfPier, isFalse);
    expect(
      read.unmodeled.containsKey(key),
      isFalse,
      reason: 'a stale served copy must not ride along beside the field',
    );
  });
}

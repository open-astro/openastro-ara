import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/profile_draft.dart';
import 'package:openastroara/screens/wizard/wizard_save.dart';
import 'package:openastroara/state/settings/rig_setup_state.dart';

import '../../support/fake_section_rig.dart';
import '../../support/settings_values.dart';

const _held = RigSetup(
  slewSettleSeconds: 9,
  rotatorMinDeg: -170.5,
  rotatorMaxDeg: 170,
  bridgeAddress: 'bridge.lan',
);
const _heldJson = {
  'slew_settle_seconds': 9,
  'rotator_min_angle_deg': -170.5,
  'rotator_max_angle_deg': 170.0,
  'alpaca_bridge_address': 'bridge.lan',
};

FakeSectionRig _rig([Map<String, Map<String, Object?>> more = const {}]) =>
    FakeSectionRig({...rigDefaults, 'storage': rigStorage, ...more});

/// A new profile that exists already, so Save writes its sections.
ProfileDraft _draft() => ProfileDraft()
  ..profileName = 'P'
  ..savedProfileId = 'p';

void main() {
  test('each answer about the meridian flip is what the rig then does, and '
      'reads back as the same answer', () {
    const auto = TestSafetyPolicies(meridianFlipAuto: true, stopBeforeMeridianMin: 0);
    const early = TestSafetyPolicies(meridianFlipAuto: false, stopBeforeMeridianMin: 12);
    for (final (base, choice, isAuto, stop) in [
      (auto, MeridianFlipBehavior.auto, true, 0),
      (early, MeridianFlipBehavior.auto, true, 12),
      (auto, MeridianFlipBehavior.prompt, false, 5),
      (early, MeridianFlipBehavior.prompt, false, 12),
      (early, MeridianFlipBehavior.never, false, 0),
    ]) {
      final out = applyDraftToSafety(base, _draft()..mount.meridianFlip = choice);
      expect(out.meridianFlipAuto, isAuto, reason: choice.name);
      expect(out.stopBeforeMeridianMin, stop, reason: choice.name);
      expect(meridianFlipOf(out), choice);
    }
    for (final base in [auto, early]) {
      final out = applyDraftToSafety(base, _draft());
      expect(out.meridianFlipAuto, base.meridianFlipAuto);
      expect(out.stopBeforeMeridianMin, base.stopBeforeMeridianMin);
    }
  });

  test('the rig setup takes what was typed, drops what was emptied and keeps '
      'the rest', () {
    expect(applyDraftToRigSetup(_held, _draft()), _held);
    final typed = _draft()
      ..alpacaBridgeAddress = ' other:6801 '
      ..mount.settleTimeAfterSlew = Duration.zero;
    typed.rotator
      ..minAngleDeg = 350
      ..maxAngleDeg = 10;
    expect(
      applyDraftToRigSetup(_held, typed),
      const RigSetup(
        slewSettleSeconds: 0,
        rotatorMinDeg: 350,
        rotatorMaxDeg: 10,
        bridgeAddress: 'other:6801',
      ),
    );
    final emptied = _draft()
      ..clearedFields.addAll([
        ClearableField.settleTimeAfterSlew,
        ClearableField.rotatorLimits,
        ClearableField.alpacaBridgeAddress,
      ]);
    expect(applyDraftToRigSetup(_held, emptied), const RigSetup());
  });

  test('what the rig would refuse is left out', () {
    final d = _draft()
      ..alpacaBridgeAddress = 'http://bridge'
      ..mount.settleTimeAfterSlew = const Duration(seconds: 500);
    d.rotator.minAngleDeg = 0; // no maximum
    expect(applyDraftToRigSetup(_held, d), _held);
  });

  test('a new profile writes the rig setup once, with the tag it read', () async {
    final rig = _rig({'rig-setup': _heldJson});
    await saveWizardProfile(
      rig.api(),
      _draft()..mount.settleTimeAfterSlew = const Duration(seconds: 3),
    );
    final put = rig.puts.singleWhere((p) => p.section == 'rig-setup');
    expect(put.ifMatch, '"rig-setup-v1"');
    expect(put.body, {..._heldJson, 'slew_settle_seconds': 3});
  });

  test('untouched, or typed as it was, the rig setup is not written', () async {
    for (final d in [
      _draft(),
      _draft()..mount.settleTimeAfterSlew = const Duration(seconds: 9),
    ]) {
      final rig = _rig({'rig-setup': _heldJson});
      await saveWizardProfile(rig.api(), d);
      expect(rig.puts.map((p) => p.section), isNot(contains('rig-setup')));
    }
    // A rig that cannot be asked for it does not stop a save that needs none.
    final rig = _rig()..failGet.add('rig-setup');
    await saveWizardProfile(rig.api(), _draft());
  });

  test('a rig without the section still saves the rest', () async {
    final rig = FakeSectionRig(
      {...rigDefaults, 'storage': rigStorage}..remove('rig-setup'),
    );
    await saveWizardProfile(
      rig.api(),
      _draft()
        ..mount.settleTimeAfterSlew = const Duration(seconds: 3)
        ..mount.meridianFlip = MeridianFlipBehavior.never,
    );
    expect(rig.puts.map((p) => p.section), contains('site'));
    final safety = rig.sectionOf('safety')! as Map;
    expect(safety['meridian_flip_auto'], isFalse);
  });

  test('a rig setup the rig does not take fails the save', () async {
    final rig = _rig()..failPut.add('rig-setup');
    await expectLater(
      saveWizardProfile(rig.api(), _draft()..alpacaBridgeAddress = 'bridge'),
      throwsA(anything),
    );
  });
}

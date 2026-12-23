import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/services/profile_api.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/settings/rig_setup_state.dart';

import '../../support/fake_section_rig.dart';

void main() {
  test('rotator limits: both or neither, and never a full turn', () {
    for (final (double? min, double? max, problem) in [
      (null, null, null),
      (-170.0, 170.0, null),
      (350.0, 10.0, null),
      (0.0, 358.0, null),
      (10.0, null, RotatorLimitsProblem.oneMissing),
      (null, 10.0, RotatorLimitsProblem.oneMissing),
      (-361.0, 10.0, RotatorLimitsProblem.outOfBounds),
      (0.0, 360.5, RotatorLimitsProblem.outOfBounds),
      (double.nan, 10.0, RotatorLimitsProblem.outOfBounds),
      (90.0, 90.0, RotatorLimitsProblem.sameAngle),
      (360.0, 0.0, RotatorLimitsProblem.sameAngle),
      (0.0, 360.0, RotatorLimitsProblem.fullTurn),
      (-180.0, 180.0, RotatorLimitsProblem.fullTurn),
    ]) {
      expect(rotatorLimitsProblem(min, max), problem, reason: '$min to $max');
    }
  });

  test('an AlpacaBridge address is a host with or without a port', () {
    for (final ok in [
      null, '', '  ', 'bridge', 'bridge.lan', 'bridge.lan:6801', //
      '10.0.0.5:11111', ' 10.0.0.5 ', 'fe80::1', '[fe80::1]:6800',
    ]) {
      expect(bridgeAddressAllowed(ok), isTrue, reason: '$ok');
    }
    for (final bad in [
      'http://bridge', 'bridge:port', 'bridge:0', 'bridge:70000', ':6800', //
      'two words', 'bridge/setup', '[nope]:6800', 'bridge:',
    ]) {
      expect(bridgeAddressAllowed(bad), isFalse, reason: bad);
    }
  });

  test('the app and the rig allow the same bridge addresses', () {
    final cases =
        jsonDecode(
              File(
                '../../OpenAstroAra.Test/bridge-addresses.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    for (final ok in cases['allowed'] as List) {
      expect(bridgeAddressAllowed(ok as String), isTrue, reason: '"$ok"');
    }
    for (final bad in cases['refused'] as List) {
      expect(bridgeAddressAllowed(bad as String), isFalse, reason: '"$bad"');
    }
  });

  test('the rig setup keeps each null as a value, and a reply without a key '
      'is no copy', () {
    const all = RigSetup(
      slewSettleSeconds: 9,
      rotatorMinDeg: -170.5,
      rotatorMaxDeg: 170,
      bridgeAddress: 'bridge.lan:6801',
    );
    for (final v in [all, const RigSetup(), all.withSettle(0)]) {
      expect(ProfileApi.rigSetupFromJson(ProfileApi.rigSetupToJson(v)), v);
    }
    expect(ProfileApi.rigSetupToJson(const RigSetup()), rigDefaults['rig-setup']);
    expect(
      () => ProfileApi.rigSetupFromJson(
        {...rigDefaults['rig-setup']!}..remove('slew_settle_seconds'),
      ),
      throwsFormatException,
    );
  });

  test('a rig without the section reads as too old, any other failure as a '
      'failure', () async {
    expect(await readRigSetup(FakeSectionRig({}).api()), isNull);
    final rig = FakeSectionRig({...rigDefaults})..failGet.add('rig-setup');
    await expectLater(readRigSetup(rig.api()), throwsA(isA<DioException>()));
  });

  test('a settle time out of range is not taken, a blank address is none', () async {
    final rig = FakeSectionRig({...rigDefaults});
    final c = ProviderContainer(
      overrides: [profileApiProvider.overrideWithValue(rig.api())],
    );
    addTearDown(c.dispose);
    c.listen(rigSetupProvider, (_, _) {});
    final n = c.read(rigSetupProvider.notifier);
    await n.load(rig.api());
    n
      ..setSettle(121)
      ..setBridge(' bridge ');
    expect(c.read(rigSetupProvider).value, const RigSetup(bridgeAddress: 'bridge'));
    n
      ..setSettle(120)
      ..setBridge('  ');
    expect(c.read(rigSetupProvider).value, const RigSetup(slewSettleSeconds: 120));
  });
}

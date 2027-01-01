import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/run_start_body.dart';

Map<String, dynamic> step(String type, [Map<String, dynamic> fields = const {}]) =>
    {...instructionForType(type)!.build(), ...fields};

Map<String, dynamic> light() => step(takeExposureType);

Map<String, dynamic> block(String name, List<Map<String, dynamic>> steps,
        {List<Map<String, dynamic>> until = const []}) =>
    withConditions(
        withChildren(step(sequentialContainerType, {'Name': name}), steps), until);

Map<String, dynamic> loop(int n) =>
    conditionForType(loopConditionType)!.build()..['Iterations'] = n;

const dawn = 'Nautical Dawn';

/// What each block named in [names] repeats until: "x30", "dawn", "other".
List<String> rules(Map<String, dynamic> root, String name) {
  Map<String, dynamic>? find(Map<String, dynamic> n) {
    if (n['Name'] == name) return n;
    return childrenOf(n).map(find).nonNulls.firstOrNull;
  }

  return [
    for (final c in conditionsOf(find(root)!))
      dawnLabel(c) ??
          (c[r'$type'] == loopConditionType ? 'x${c['Iterations']}' : 'other'),
  ];
}

void main() {
  test('a hand-made block that runs once ends at dawn and still runs once', () {
    final plan = block('Night', [
      step(unparkScopeType),
      block('M31', [light(), light()]),
      step(parkScopeType),
    ]);
    final out = withDawnStops(plan, (label: dawn, offset: 0));
    expect(out.all, isTrue);
    expect(rules(out.body, 'M31'), ['x1', dawn]);
    expect(rules(out.body, 'Night'), isEmpty, reason: 'the park has to run after dawn');
  });

  test('every filter of a template stops at dawn and keeps its frame count', () {
    final body = (jsonDecode(File('../../OpenAstroAra.Server/templates/lrgb-dso.json').readAsStringSync())
        as Map<String, dynamic>)['body'] as Map<String, dynamic>;
    final out = withDawnStops(body, (label: dawn, offset: 0));
    expect(out.all, isTrue);
    expect(rules(out.body, 'L x30'), ['x30', dawn]);
    expect(withoutDawnStops(out.body), body, reason: 'unticked, the plan is as it was');
  });

  test('a block that also ends the night is not stopped, the one inside it is', () {
    final plan = block('Night', [
      block('All', [
        block('M31', [light()], until: [loop(5)]),
        step(warmCameraType),
      ]),
    ]);
    final out = withDawnStops(plan, (label: dawn, offset: 0));
    expect(rules(out.body, 'All'), isEmpty);
    expect(rules(out.body, 'M31'), ['x5', dawn]);
    expect(out.all, isTrue);
  });

  test('a light frame outside any block cannot stop, and darks need no stop', () {
    expect(withDawnStops(block('Night', [light()]), (label: dawn, offset: 0)).all, isFalse);
    final darks = block('Night', [
      block('Darks', [step(takeExposureType, {'ImageType': 'DARK'})], until: [loop(20)]),
    ]);
    expect(takesLights(darks), isFalse);
    expect(withDawnStops(darks, (label: dawn, offset: 0)).body, darks);
  });

  test('the lights in a parallel block stop in their own blocks', () {
    final plan = block('Night', [
      block('Both', [block('M31', [light()])])
        ..[r'$type'] = 'OpenAstroAra.Sequencer.Container.ParallelContainer, OpenAstroAra.Sequencer',
    ]);
    final out = withDawnStops(plan, (label: dawn, offset: 0)).body;
    expect(rules(out, 'Both'), isEmpty);
    expect(rules(out, 'M31'), ['x1', dawn]);
  });

  test('a dawn stop the plan already has is left alone; a loop until dawn is never taken out', () {
    final plan = block('Night', [
      block('M31', [light()], until: [loop(9), dawnCondition('Civil Dawn')]),
      block('M42', [light()], until: [dawnCondition('Civil Dawn')]),
    ]);
    expect(withDawnStops(plan, (label: dawn, offset: 0)).body, plan);
    expect(dawnStopsIn(plan), {(label: 'Civil Dawn', offset: 0)});
    final off = withoutDawnStops(plan);
    expect(rules(off, 'M31'), ['x9']);
    expect(rules(off, 'M42'), ['Civil Dawn'], reason: 'without it the block would run once');
  });

  test('a plan that waits for the dark itself can start by day', () {
    final dusk = step(waitForTimeType, {'SelectedProvider': timeProviderValue('Astronomical Dusk')});
    expect(waitsForTheNight(block('N', [dusk, block('M31', [light()])])), isTrue);
    expect(waitsForTheNight(block('N', [block('M31', [dusk, light()])])), isTrue);
    expect(waitsForTheNight(block('N', [block('M31', [light()]), dusk])), isFalse);
    expect(waitsForTheNight(block('N', [block('M31', [light()])])), isFalse);
    expect(waitsForTheNight(block('N', [step(waitForTimeType, {'Hours': 21}), block('M31', [light()])])), isFalse,
        reason: 'the start time of an earlier night is not the plan\'s own');
  });

  test('the park goes after the last block and before the warm-up, and comes out again', () {
    final plan = block('Night', [block('M31', [light()]), step(warmCameraType)]);
    final parked = withParkAtEnd(plan, true);
    expect([for (final c in childrenOf(parked)) c[r'$type']],
        [sequentialContainerType, parkScopeType, warmCameraType]);
    expect(parksAtEnd(parked), isTrue);
    expect(withParkAtEnd(parked, true), parked);
    expect(withParkAtEnd(parked, false), plan);
  });

  Map<String, dynamic> raw(String type) =>
      {r'$type': 'OpenAstroAra.Sequencer.SequenceItem.$type, OpenAstroAra.Sequencer'};
  final m31 = block('M31', [light()]);

  test("a loose park after the last target is the plan's end, whatever step follows it (#2456)", () {
    for (final last in [
      raw('Switch.SetSwitchValue'),
      raw('Connect.DisconnectAllEquipment'),
      block('Darks', [step(takeExposureType, {'ImageType': 'DARK'})]),
    ]) {
      final plan = block('Night', [step(unparkScopeType), m31, step(parkScopeType), last]);
      expect(parksAtEnd(plan), isTrue);
      expect(withParkAtEnd(plan, true), plan, reason: 'no second park');
      expect(withParkAtEnd(plan, false), block('Night', [step(unparkScopeType), m31, last]));
    }
    for (final again in [step(unparkScopeType), m31]) {
      expect(parksAtEnd(block('Night', [m31, step(parkScopeType), again])), isFalse,
          reason: 'the mount does not stay parked');
    }
  });

  test('the park goes in before the steps that put the rig away (#2456)', () {
    for (final away in [
      raw('Switch.SetSwitchValue'),
      raw('Connect.DisconnectEquipment'),
      raw('Connect.DisconnectAllEquipment'),
      raw('Dome.CloseDomeShutter'),
      // The End area of an imported NINA plan.
      block('End', [step(warmCameraType), raw('Connect.DisconnectAllEquipment')]),
    ]) {
      expect(withParkAtEnd(block('Night', [m31, away, step(warmCameraType)]), true),
          block('Night', [m31, step(parkScopeType), away, step(warmCameraType)]));
    }
  });

  test('the park goes in after an empty block, which can still get a target (#2456)', () {
    expect(withParkAtEnd(block('Night', [m31, block('Next', [])]), true),
        block('Night', [m31, block('Next', []), step(parkScopeType)]));
  });

  test("a park inside a block is the plan's own", () {
    final plan = block('Night', [block('End', [step(parkScopeType)])]);
    expect(parksAtEnd(plan), isFalse);
    expect(parksInABlock(plan), isTrue);
  });
}

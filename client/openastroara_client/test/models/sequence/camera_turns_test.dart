import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/camera_turns.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';

Map<String, dynamic> _plan(String name, double? angle, {bool chosen = true}) => buildImagingRunBody(
  raDeg: 10,
  decDeg: 41,
  targetName: name,
  exposureSeconds: 120,
  frameCount: 10,
  positionAngleDeg: angle,
  angleChosen: chosen,
);

/// One list of the night with every target of [plans].
Map<String, dynamic> _night(List<Map<String, dynamic>> plans) => withChildren(
  plans.first,
  [for (final p in plans) ...childrenOf(p)],
);

void main() {
  test('a target needs a turn when its angle is another one than the framed target before it', () {
    expect(cameraTurnsAt([35, 35.4, 80, null, 80, 35]), {0, 2, 5});
    expect(cameraTurnsAt([null, null]), isEmpty);
  });

  test('half a circle is the same framing, also across 0°', () {
    expect(cameraTurnsAt([35, 215]), {0});
    expect(cameraTurnsAt([0.3, 179.8, 359.9]), {0});
    expect(cameraTurnsAt([35, 270]), {0, 1});
  });

  test("a plan's targets are read with their name and angle, 0° too", () {
    final body = _night([
      _plan('M 31', 0),
      _plan('M 33', null),
      _plan('M 45', 120),
      _plan('M 42', 300),
    ]);
    expect(cameraTurnsIn(body), [
      (name: 'M 31', angleDeg: 0.0),
      (name: 'M 45', angleDeg: 120.0),
    ]);
  });

  test('a frame whose angle nobody touched needs no turn', () {
    expect(cameraTurnsIn(_plan('M 31', 0, chosen: false)), isEmpty);
    expect(cameraTurnsIn(_plan('M 31', 35, chosen: false)), hasLength(1), reason: 'turned in the step editor later');
  });

  test('a new Center and Rotate says nothing about the angle, until somebody sets it', () {
    final step = instructionForType(centerAndRotateType)!.build();
    expect(hasFramingAngle(step), isFalse);
    expect(hasFramingAngle({...step, ...framingAngle(0)}), isTrue, reason: 'typed, 0° too');
    expect(hasFramingAngle({...step, ...framingAngle(0), 'Inherited': true}), isTrue);
  });

  test('an imported 0° that nobody chose is no angle, and an imported target has its own name', () {
    Map<String, dynamic> imported(double angle) => {
      'Items': [
        {
          'Name': '',
          'Target': {'TargetName': 'NGC 7000'},
          'Items': [
            instructionForType(centerAndRotateType)!.build()
              ..['Inherited'] = true
              ..['PositionAngle'] = angle,
          ],
        },
      ],
    };
    expect(cameraTurnsIn(imported(0)), isEmpty);
    expect(cameraTurnsIn(imported(35)), [(name: 'NGC 7000', angleDeg: 35.0)]);
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/queued_targets.dart';
import 'package:openastroara/util/input_coordinates.dart';

void main() {
  // #2501 — the condition of a Deep Sky Object block holds a copy of the target
  // that the block had before.
  test('a Deep Sky Object block is where its own target is, not the copy on its condition', () {
    List<QueuedBlock> queued(Object? target) => queuedBlocksOf(
      withChildren(instructionForType(sequentialContainerType)!.build(), [
        {
          ...buildTargetBlock(
            raDeg: 83.8,
            decDeg: -5.4,
            targetName: 'Helix',
            exposureSeconds: 60,
            frameCount: 3,
          ),
          r'$type': deepSkyObjectContainerType,
          'Target': {...defaultTarget, 'InputCoordinates': target},
        },
      ]),
    );

    expect(queued(inputCoordinatesFromDeg(337.4, -20.8)).single.raDeg, closeTo(337.4, 1e-3));
    expect(queued(defaultCoordinates), isEmpty);
  });
}

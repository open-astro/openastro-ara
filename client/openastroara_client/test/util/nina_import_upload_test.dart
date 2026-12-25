import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/node_display.dart';
import 'package:openastroara/models/sequence/slew_target_body.dart';
import 'package:openastroara/util/nina_import.dart';

/// What an import uploads. `OpenAstroAra.Test/fixtures/nina-import/` holds the
/// upload for every NINA sample file, and the daemon's `NinaImportUploadTest`
/// stores, reads and runs those same files: neither side can change its
/// sequence format alone. After a change here on purpose, write the files anew
/// with `flutter test --update-goldens test/util/nina_import_upload_test.dart`
/// and run the daemon's test.
Map<String, dynamic> _read(File file) =>
    jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

Map<String, dynamic> _nina(String name) =>
    _read(File('test/fixtures/nina/$name.json'));

/// The labels of [node] and of everything under it, as the editor lists them.
List<String> _labels(Map<String, dynamic> node) => [
  nodeLabel(node),
  for (final child in childrenOf(node)) ..._labels(child),
];

void main() {
  test('the upload of every NINA sample file is the one the daemon is tested with', () {
    final samples = Directory(
      'test/fixtures/nina',
    ).listSync().whereType<File>();
    expect(samples, isNotEmpty);
    for (final sample in samples) {
      final name = sample.uri.pathSegments.last;
      final upload = ninaSequenceToUpload(_read(sample)).body;
      final checked = File('../../OpenAstroAra.Test/fixtures/nina-import/$name');
      if (autoUpdateGoldenFiles) checked.writeAsStringSync(jsonEncode(upload));
      expect(jsonEncode(upload), jsonEncode(_read(checked)), reason: name);
    }
  });

  test('the upload keeps every property of the file and changes only type names', () {
    final file = _nina('target_block');
    final upload = ninaSequenceToUpload(file).body;
    Object? bare(Object? v) => switch (v) {
      Map m => {
        for (final e in m.entries)
          if (e.key != r'$type') e.key: bare(e.value),
      },
      List l => [for (final e in l) bare(e)],
      _ => v,
    };
    expect(bare(upload), {
      ...bare(file) as Map,
      'schemaVersion': sequenceSchemaVersion,
    });
    expect(file, _nina('target_block'), reason: 'the file itself is left alone');
  });

  test('the editor opens an import with its areas, target and steps by name', () {
    final body = ninaSequenceToUpload(_nina('area_containers')).body;
    expect(_labels(body), [
      'Real shape',
      'Start',
      'Cool Camera',
      'Unpark Scope',
      'Targets',
      'M42',
      'Slew to RA/Dec',
      'Take Exposure',
      'End',
      'Warm Camera',
      'Park Scope',
    ]);
    final exposure = nodeAt(body, [1, 0, 1])!;
    expect(exposure[r'$type'], takeExposureType);
    expect(
      instructionForType(exposure[r'$type'] as String)!.fields,
      isNotEmpty,
      reason: 'its settings can be edited',
    );
  });

  test('a type from before NINA had modules is found in its new place', () {
    final body = ninaSequenceToUpload({
      r'$type': 'NINA.Sequencer.Container.SequentialContainer, NINA',
      'Items': [
        {r'$type': 'NINA.Sequencer.SequenceItem.Imaging.TakeExposure, NINA'},
      ],
    }).body;
    expect(body[r'$type'], sequentialContainerType);
    expect((body['Items'] as List).single, {r'$type': takeExposureType});
  });

  test('a sequence shared from Ara is uploaded as written', () {
    final shared = {
      'schemaVersion': sequenceSchemaVersion,
      r'$type': sequentialContainerType,
      'Items': {r'$values': <Object?>[]},
    };
    final t = ninaSequenceToUpload(shared);
    expect(t.body, shared);
    expect(t.warnings, isEmpty);
  });

  test('a file in a format the daemon does not store is refused', () {
    expect(
      () => ninaSequenceToUpload({
        'schemaVersion': schemaVersion,
        'root': {'kind': 'root'},
      }),
      throwsA(
        isA<NinaImportRefused>().having(
          (e) => e.refusal,
          'refusal',
          NinaRefusal.notNina,
        ),
      ),
    );
  });

  test('what the daemon has no class for is kept as found, with its warning', () {
    final file = _nina('unsupported');
    final t = ninaSequenceToUpload(file);
    expect(t.warnings, translateNinaSequence(file).warnings);
    expect(t.warnings, isNotEmpty);
    expect(childrenOf(t.body)[1], childrenOf(file)[1]);
  });
}

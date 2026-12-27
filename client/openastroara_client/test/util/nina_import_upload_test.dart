import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/imaging_run_body.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/node_display.dart';
import 'package:openastroara/models/sequence/slew_target_body.dart';
import 'package:openastroara/models/sequence/trigger_catalog.dart';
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

  test('a plan that was run before starts from zero, shared from Ara or not', () {
    Map<String, dynamic> file(String namespace) => {
      r'$type': '$namespace.Container.SequentialContainer, $namespace',
      'Conditions': [
        {
          r'$type': '$namespace.Conditions.LoopCondition, $namespace',
          'CompletedIterations': 20,
          'Iterations': 20,
        },
      ],
      'Items': [
        {
          r'$type': '$namespace.SequenceItem.Imaging.TakeExposure, $namespace',
          'ExposureCount': 7,
          'ExposureTime': 300.0,
        },
        // A plugin's own setting is not a count of ours.
        {
          r'$type': 'NINA.Plugin.Example.Burst, NINA.Plugin.Example',
          'ExposureCount': 12,
        },
      ],
    };
    for (final body in [
      ninaSequenceToUpload(file('NINA.Sequencer')).body,
      ninaSequenceToUpload({
        ...file('OpenAstroAra.Sequencer'),
        'schemaVersion': sequenceSchemaVersion,
      }).body,
    ]) {
      final loop = conditionsOf(body).single;
      expect((loop['CompletedIterations'], loop['Iterations']), (0, 20));
      final [shot, burst] = childrenOf(body);
      expect((shot['ExposureCount'], shot['ExposureTime']), (0, 300.0));
      expect(burst['ExposureCount'], 12);
    }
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

  test('steps that share a filter or a binning each have their own in the editor', () {
    final body = ninaSequenceToUpload(_nina('shared_values')).body;
    List<Object?> plan(Map<String, dynamic> body, NodePath target) => [
      for (final step in childrenOf(nodeAt(body, target)!))
        filterInfoName(step['Filter']) ?? (step['Binning'] as Map)['X'],
    ];
    const both = ['Ha', 2, 'L', 1];
    expect(plan(body, [1, 0]), both);
    expect(plan(body, [1, 1]), both, reason: 'the file only names them here');
    expect(plan(removeAt(body, [1, 0]), [1, 0]), both);
    final changed = setField(body, [1, 0, 0], 'Filter', buildFilterInfo('R'));
    expect(plan(changed, [1, 1]), both);
  });

  test('a shared value is found where the file has it in full, a plugin step included', () {
    const dawn = 'NINA.Sequencer.Utility.DateTimeProvider.NauticalDawnProvider';
    const until = 'NINA.Sequencer.Conditions.TimeCondition, NINA.Sequencer';
    final body = ninaSequenceToUpload({
      r'$type': 'NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer',
      'Conditions': [
        {
          r'$type': until,
          'SelectedProvider': {r'$id': '8', r'$type': '$dawn, NINA.Sequencer'},
        },
        {
          r'$type': until,
          'SelectedProvider': {r'$ref': '8'},
        },
      ],
      'Items': [
        {
          r'$type': 'NINA.Plugin.Example.IfInstruction, NINA.Plugin.Example',
          'Then': {
            r'$id': '9',
            r'$type': 'NINA.Core.Model.Equipment.FilterInfo, NINA.Core',
            '_name': 'Ha',
          },
        },
        {
          r'$type': 'NINA.Sequencer.SequenceItem.FilterWheel.SwitchFilter, NINA.Sequencer',
          'Filter': {r'$ref': '9'},
        },
      ],
    }).body;
    expect(filterInfoName(childrenOf(body)[1]['Filter']), 'Ha');
    expect(conditionsOf(body).map((c) => timeProviderLabel(c['SelectedProvider'])), [
      'Nautical Dawn',
      'Nautical Dawn',
    ]);
  });

  test('a link to another step stays a link', () {
    final plugin = {
      r'$type': 'NINA.Plugin.Example.RepeatInstruction, NINA.Plugin.Example',
      'Step': {r'$ref': '2'},
      'Parent': {r'$ref': '1'},
    };
    final body = ninaSequenceToUpload({
      r'$id': '1',
      r'$type': 'NINA.Sequencer.Container.SequentialContainer, NINA.Sequencer',
      'Items': [
        {
          r'$id': '2',
          r'$type': 'NINA.Sequencer.SequenceItem.Telescope.ParkScope, NINA.Sequencer',
          'Parent': {r'$ref': '1'},
        },
        plugin,
      ],
    }).body;
    expect(childrenOf(body)[1], plugin);
  });

  test('a step of the Connector plugin gets the name Ara has for it', () {
    final body = ninaSequenceToUpload(_nina('connector_plugin')).body;
    final reconnect = triggerForType(triggersOf(body)[0][r'$type'] as String);
    expect(reconnect?.fields.map((f) => f.key), ['SelectedDevice']);
    expect(
      childrenOf(body)[1][r'$type'],
      'OpenAstroAra.Sequencer.SequenceItem.Connect.ConnectEquipment, OpenAstroAra.Sequencer',
    );
  });

  test('a sequence shared from Ara is uploaded as written', () {
    final shared = buildImagingRunBody(
      raDeg: 83.8,
      decDeg: -5.4,
      targetName: 'M42',
      exposureSeconds: 60,
      frameCount: 10,
      filterPlan: const [
        FilterPlanStep(filterName: 'Ha', exposureSeconds: 300, frameCount: 5),
        FilterPlanStep(filterName: 'L', exposureSeconds: 60, frameCount: 5),
      ],
      coolToC: -10,
      warmAtEnd: true,
      autofocusEveryNExposures: 20,
      positionAngleDeg: 30,
      startGuiding: true,
      ditherEveryNExposures: 3,
      stopAtDawn: 'Nautical Dawn',
      parkAtEnd: true,
      flatsAfter: true,
    );
    final t = ninaSequenceToUpload(shared);
    expect(t.body, shared);
    expect(t.warnings, isEmpty);
  });

  // A plan that an earlier Ara imported has NINA's areas, plugin steps and
  // shared values under Ara's names, in the stored format.
  Map<String, dynamic> shared(String name) => {
    'schemaVersion': sequenceSchemaVersion,
    ...jsonDecode(
          jsonEncode(
            _nina(name),
          ).replaceAll('NINA.Sequencer', 'OpenAstroAra.Sequencer'),
        )
        as Map<String, dynamic>,
  };

  for (final name in ['area_containers', 'shared_values']) {
    test('$name shared from Ara is uploaded like the NINA file itself', () {
      expect(
        jsonEncode(
          ninaSequenceToUpload(shared(name)).body,
        ).replaceAll('OpenAstroAra.Sequencer', 'NINA.Sequencer'),
        jsonEncode({
          'schemaVersion': sequenceSchemaVersion,
          ...ninaSequenceToUpload(_nina(name)).body,
        }).replaceAll('OpenAstroAra.Sequencer', 'NINA.Sequencer'),
      );
    });
  }

  test('a shared sequence names the steps Ara cannot run', () {
    expect(
      ninaSequenceToUpload(shared('unsupported')).warnings.first.name,
      startsWith('NINA.Plugin.Example.'),
    );
  });

  test('a shared sequence with a filter that is gone is no reason to refuse it', () {
    final body = ninaSequenceToUpload({
      'schemaVersion': sequenceSchemaVersion,
      r'$type': sequentialContainerType,
      'Items': [
        {
          r'$type': switchFilterType,
          'Filter': {r'$ref': '5'},
        },
      ],
    }).body;
    expect(childrenOf(body).single, {
      r'$type': switchFilterType,
      'Filter': null,
    });
  });

  test('a file in a format the daemon does not store is refused', () {
    for (final file in [
      {
        'schemaVersion': schemaVersion,
        'root': {'kind': 'root'},
      },
      {
        'schemaVersion': 'openastroara-sequence-v9',
        r'$type': sequentialContainerType,
      },
    ]) {
      expect(
        () => ninaSequenceToUpload(file),
        throwsA(
          isA<NinaImportRefused>().having(
            (e) => e.refusal,
            'refusal',
            NinaRefusal.notNina,
          ),
        ),
      );
    }
  });

  test('what the daemon has no class for is kept as found, with its warning', () {
    final file = _nina('unsupported');
    final t = ninaSequenceToUpload(file);
    expect(t.warnings, translateNinaSequence(file).warnings);
    expect(t.warnings, isNotEmpty);
    expect(childrenOf(t.body)[1], childrenOf(file)[1]);
  });
}

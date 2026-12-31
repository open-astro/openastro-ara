import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/block_target.dart';
import 'package:openastroara/models/sequence/camera_turns.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/node_display.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/sequence/trigger_catalog.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/util/input_coordinates.dart';
import 'package:openastroara/widgets/sequencer/sequence_field_editor.dart';

// #2501 — a Deep Sky Object block shows and edits its target, and the steps in
// it say when they go there.

Map<String, dynamic> _new(String type) => instructionForType(type)!.build();

final _m31 = {
  ...defaultTarget,
  'TargetName': 'M 31',
  'PositionAngle': 35.0,
  'InputCoordinates': inputCoordinatesFromDeg(10.6847, 41.269),
};

/// A plan with one new Deep Sky Object block, and [steps] in it.
Map<String, dynamic> _plan({
  Map<String, dynamic>? target,
  List<Map<String, dynamic>> steps = const [],
}) {
  var body = _new(sequentialContainerType);
  body = insertChild(body, const [], 0, {
    ..._new(deepSkyObjectContainerType),
    'Target': ?target,
  });
  for (final (i, step) in steps.indexed) {
    body = insertChild(body, const [0], i, step);
  }
  return body;
}

Future<SequenceEditorController> _open(
  WidgetTester tester,
  Map<String, dynamic> body,
  NodePath path, {
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(900, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  final editor = container.read(sequenceEditorProvider.notifier)
    ..load(SequenceDetail(id: 's', body: body))
    ..select(path);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SequenceFieldEditor()),
      ),
    ),
  );
  return editor;
}

Map<String, dynamic> _at(WidgetTester tester, NodePath path) {
  final scope = tester.element(find.byType(SequenceFieldEditor));
  final body = ProviderScope.containerOf(scope).read(sequenceEditorProvider)!.body;
  return nodeAt(body, path)!;
}

String _text(WidgetTester tester, String key) => tester
    .widget<TextField>(
      find.descendant(of: find.byKey(Key(key)), matching: find.byType(TextField)),
    )
    .controller!
    .text;

void main() {
  testWidgets('a new block shows an empty target, warns, and takes a name and coordinates', (tester) async {
    await _open(tester, _plan(), const [0]);
    expect(_at(tester, const [0])['Target'], defaultTarget);
    expect(find.textContaining('No target yet.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('Target_name')), 'M 31');
    await tester.enterText(find.byKey(const Key('Target_ra_m')), '42');
    await tester.enterText(find.byKey(const Key('Target_dec_d')), '41');
    await tester.pump();

    final block = _at(tester, const [0]);
    expect(find.textContaining('No target yet.'), findsNothing);
    expect(blockTargetName(block), 'M 31');
    expect(nodeLabel(block), 'M 31', reason: 'the tree names the block after its target');
    expect(positionIn(blockTargetCoordinates(block)), (raDeg: 10.5, decDeg: 41.0));
  });

  testWidgets('an edit of a target keeps the angle that came with it', (tester) async {
    await _open(tester, _plan(target: _m31), const [0]);
    expect(_text(tester, 'Target_dec_d'), '41');

    await tester.enterText(find.byKey(const Key('Target_name')), 'Andromeda');
    await tester.pump();

    expect(_at(tester, const [0])['Target'], {..._m31, 'TargetName': 'Andromeda'});
  });

  testWidgets('a slew in a block without a target says that it fails', (tester) async {
    await _open(tester, _plan(steps: [_new(slewScopeToRaDecType)]), const [0, 0]);
    expect(find.textContaining('This block has no target, so this step fails.'), findsOneWidget);
  });

  testWidgets('a slew shows the target of its block, takes its own coordinates, and goes back', (tester) async {
    final editor = await _open(tester, _plan(target: _m31, steps: [_new(slewScopeToRaDecType)]), const [0, 0]);
    expect(find.textContaining('Goes to the target of this block, M 31.'), findsOneWidget);
    expect(_text(tester, 'Coordinates_dec_d'), '41');

    await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '12');
    await tester.pump();
    expect(find.textContaining('Goes to its own coordinates'), findsOneWidget);
    expect(goesToBlockTarget(_at(tester, const [0, 0])), isFalse);
    expect(_text(tester, 'Coordinates_ra_m'), '42', reason: 'the rest of the target stays');

    await tester.tap(find.text('Go to M 31 instead'));
    await tester.pump();
    expect(_at(tester, const [0, 0])['Inherited'], isTrue);
    expect(_text(tester, 'Coordinates_dec_d'), '41');

    editor
      ..undo()
      ..select(const [0, 0]);
    await tester.pump();
    expect(_text(tester, 'Coordinates_dec_d'), '12', reason: 'one undo takes back the whole choice');
    expect(find.textContaining('Goes to its own coordinates'), findsOneWidget);
  });

  testWidgets('the target of the block goes into the step without its ids', (tester) async {
    // A plan from NINA, or one that the rig saved, has an id on each object, and
    // the rig does not load a step that has the id of another object.
    final target = {
      r'$id': '5',
      ..._m31,
      'InputCoordinates': {r'$id': '6', ...inputCoordinatesFromDeg(10.6847, 41.269)},
    };
    final step = {
      ..._new(slewScopeToRaDecType),
      'Coordinates': {r'$id': '9', ...inputCoordinatesFromDeg(200, 50)},
      'Inherited': false,
    };
    await _open(tester, _plan(target: target, steps: [step]), const [0, 0]);

    await tester.tap(find.byType(TextButton));
    await tester.pump();

    final written = _at(tester, const [0, 0]);
    expect(goesToBlockTarget(written), isTrue);
    expect(written['Coordinates'], inputCoordinatesFromDeg(10.6847, 41.269));
    expect(_at(tester, const [0])['Target'], target, reason: 'the target keeps its own');
  });

  testWidgets('a Center and Rotate shows the target of its block', (tester) async {
    await _open(tester, _plan(target: _m31, steps: [_new(centerAndRotateType)]), const [0, 0]);
    expect(find.textContaining('Goes to the target of this block, M 31.'), findsOneWidget);
    expect(_text(tester, 'Coordinates_dec_d'), '41');
  });

  for (final (why, inherited, angle, chosen) in [
    ('imported', true, 0.0, false),
    ('new', false, 0.0, false),
    ('turned', true, 35.0, true),
  ]) {
    testWidgets('own coordinates and back leave the angle of a Center and Rotate as it was: $why', (tester) async {
      final step = _new(centerAndRotateType)..addAll({'Inherited': inherited, 'PositionAngle': angle});
      await _open(tester, _plan(target: _m31, steps: [step]), const [0, 0]);
      expect(hasFramingAngle(_at(tester, const [0, 0])), chosen);

      await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '12');
      await tester.pump();
      expect(goesToBlockTarget(_at(tester, const [0, 0])), isFalse);
      expect(hasFramingAngle(_at(tester, const [0, 0])), chosen);

      await tester.tap(find.text('Go to M 31 instead'));
      await tester.pump();
      expect(hasFramingAngle(_at(tester, const [0, 0])), chosen);
    });
  }

  testWidgets('a 0° that somebody chose stays chosen when the step goes to the target of its block', (tester) async {
    final step = _new(centerAndRotateType)..['Coordinates'] = inputCoordinatesFromDeg(337.4, -20.8);
    await _open(tester, _plan(target: _m31, steps: [step]), const [0, 0]);
    expect(hasFramingAngle(_at(tester, const [0, 0])), isTrue);
    await tester.tap(find.text('Go to M 31 instead'));
    await tester.pump();
    expect(goesToBlockTarget(_at(tester, const [0, 0])), isTrue);
    expect(hasFramingAngle(_at(tester, const [0, 0])), isTrue);
  });

  testWidgets('an angle typed in the step editor is a chosen one', (tester) async {
    await _open(tester, _plan(target: _m31, steps: [_new(centerAndRotateType)]), const [0, 0]);
    final angle = find.descendant(of: find.byKey(const ValueKey('0.0/PositionAngle')), matching: find.byType(TextField));
    await tester.enterText(angle, '35');
    await tester.enterText(angle, '0');
    await tester.pump();
    expect(hasFramingAngle(_at(tester, const [0, 0])), isTrue);
  });

  testWidgets('coordinates typed on a new Center and Rotate outside a block choose no angle', (tester) async {
    await _open(tester, insertChild(_plan(), const [], 1, _new(centerAndRotateType)), const [1]);
    expect(hasFramingAngle(_at(tester, const [1])), isFalse);
    await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '12');
    await tester.pump();
    expect(hasFramingAngle(_at(tester, const [1])), isFalse);
  });

  testWidgets('a slew outside a block without coordinates warns where it goes', (tester) async {
    await _open(tester, insertChild(_plan(), const [], 1, _new(slewScopeToRaDecType)), const [1]);
    expect(find.textContaining('No coordinates yet.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '12');
    await tester.pump();
    expect(find.textContaining('No coordinates yet.'), findsNothing);
    expect(_at(tester, const [1])['Inherited'], isFalse);
  });

  testWidgets('a slew outside a block has only its own coordinates', (tester) async {
    final body = insertChild(_plan(target: _m31), const [], 1, _new(slewScopeToRaDecType));
    await _open(tester, body, const [1]);
    expect(find.byKey(const Key('Coordinates_ra_h')), findsOneWidget);
    expect(find.textContaining(RegExp('this block', caseSensitive: false)), findsNothing);
  });

  testWidgets('a loop condition uses the target of the block, a drift trigger stays where the plan has the mount', (tester) async {
    final editor = await _open(tester, _plan(target: _m31), const [0]);
    editor
      ..addConditionTo(const [0], conditionForType(aboveHorizonConditionType)!)
      ..addTriggerTo(const [0], triggerForType(centerAfterDriftType)!);
    await tester.pump();
    expect(find.text('Uses the target of this block, M 31.'), findsOneWidget);
    expect(find.textContaining('Keeps the mount where the last slew or centering step sent it'), findsOneWidget);
    expect(find.byKey(const Key('Coordinates_ra_h')), findsNothing);
  });

  testWidgets('the note is there in Portuguese too', (tester) async {
    await _open(tester, _plan(steps: [_new(slewScopeToRaDecType)]), const [0, 0], locale: const Locale('pt', 'BR'));
    expect(find.textContaining('Este bloco não tem alvo'), findsOneWidget);
  });
}

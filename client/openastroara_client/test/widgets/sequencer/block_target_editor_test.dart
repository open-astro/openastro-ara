import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/sequence/block_target.dart';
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

  testWidgets('a Center and Rotate shows the target of its block', (tester) async {
    await _open(tester, _plan(target: _m31, steps: [_new(centerAndRotateType)]), const [0, 0]);
    expect(find.textContaining('Goes to the target of this block, M 31.'), findsOneWidget);
    expect(_text(tester, 'Coordinates_dec_d'), '41');
  });

  testWidgets('a slew outside a block has only its own coordinates', (tester) async {
    final body = insertChild(_plan(target: _m31), const [], 1, _new(slewScopeToRaDecType));
    await _open(tester, body, const [1]);
    expect(find.byKey(const Key('Coordinates_ra_h')), findsOneWidget);
    expect(find.textContaining(RegExp('this block', caseSensitive: false)), findsNothing);
  });

  testWidgets('a loop condition and a trigger say that they use the target of the block', (tester) async {
    final editor = await _open(tester, _plan(target: _m31), const [0]);
    editor
      ..addConditionTo(const [0], conditionForType(aboveHorizonConditionType)!)
      ..addTriggerTo(const [0], triggerForType(centerAfterDriftType)!);
    await tester.pump();
    expect(find.text('Uses the target of this block, M 31.'), findsNWidgets(2));
    expect(find.byKey(const Key('Coordinates_ra_h')), findsNothing);
  });

  testWidgets('the note is there in Portuguese too', (tester) async {
    await _open(tester, _plan(steps: [_new(slewScopeToRaDecType)]), const [0, 0], locale: const Locale('pt', 'BR'));
    expect(find.textContaining('Este bloco não tem alvo'), findsOneWidget);
  });
}

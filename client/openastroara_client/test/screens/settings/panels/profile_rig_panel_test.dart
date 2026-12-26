import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/screens/settings/panels/profile_rig_panel.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/panel_save_registry.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import '../../../support/fake_section_rig.dart';

const _held = {
  'slew_settle_seconds': 9,
  'rotator_min_angle_deg': -170.5,
  'rotator_max_angle_deg': 170.0,
  'alpaca_bridge_address': 'bridge.lan',
};

Future<void> _pump(WidgetTester tester, FakeSectionRig rig) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeServerProvider.overrideWithValue(null),
        profileApiProvider.overrideWithValue(rig.api()),
      ],
      child: const MaterialApp(home: Scaffold(body: ProfileRigPanel())),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is EditableTextRow && w.label == label),
  matching: find.byType(TextField),
);

String _text(WidgetTester tester, String label) =>
    tester.widget<TextField>(_field(label)).controller!.text;

Future<void> _type(WidgetTester tester, String label, String text) async {
  await tester.enterText(_field(label), text);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  // The write needs the clock of the test, so pump while it runs.
  final saved =
      (tester.state(find.byType(ProfileRigPanel)) as PanelSaveRegistration)
          .panelSave();
  await tester.pumpAndSettle();
  await saved;
}

const _settle = 'Settle time after a slew (s)';
const _min = 'Minimum angle (°)';
const _max = 'Maximum angle (°)';
const _bridge = 'AlpacaBridge address';

void main() {
  testWidgets('the rig limits page shows the rig copy and saves the edits with '
      'its tag', (tester) async {
    final rig = FakeSectionRig({'rig-setup': _held});
    await _pump(tester, rig);
    expect(_text(tester, _settle), '9');
    expect(_text(tester, _min), '-170.5');
    expect(_text(tester, _max), '170');
    expect(_text(tester, _bridge), 'bridge.lan');

    await _type(tester, _settle, '');
    await _type(tester, _max, '165');
    await _type(tester, _bridge, 'other:6801');
    await _save(tester);
    expect(rig.puts.single.ifMatch, '"rig-setup-v1"');
    expect(rig.puts.single.body, {
      'slew_settle_seconds': null,
      'rotator_min_angle_deg': -170.5,
      'rotator_max_angle_deg': 165.0,
      'alpaca_bridge_address': 'other:6801',
    });
    expect(find.text('Saved.'), findsOneWidget);
  });

  testWidgets('a rotator limit takes three decimals behind a comma', (
    tester,
  ) async {
    final rig = FakeSectionRig({'rig-setup': _held});
    await _pump(tester, rig);
    await _type(tester, _min, '-90,125');
    await _type(tester, _max, '45,125');
    await _save(tester);
    final body = rig.puts.single.body as Map;
    expect(body['rotator_min_angle_deg'], -90.125);
    expect(body['rotator_max_angle_deg'], 45.125);
  });

  testWidgets('one rotator angle alone, or a bad address, is said and not saved', (
    tester,
  ) async {
    final rig = FakeSectionRig({...rigDefaults});
    await _pump(tester, rig);
    await _type(tester, _min, '-90');
    const one = 'Fill in both angles, or leave both empty.';
    expect(find.text(one), findsOneWidget);
    await _save(tester);
    expect(rig.puts, isEmpty);

    await _type(tester, _max, '90');
    expect(find.descendant(of: find.byType(ListView), matching: find.text(one)), findsNothing);
    await _type(tester, _bridge, 'http://bridge');
    expect(
      find.descendant(
        of: find.byType(ListView),
        matching: find.textContaining('Use host or host:port'),
      ),
      findsOneWidget,
    );
    await _save(tester);
    expect(rig.puts, isEmpty);

    await _type(tester, _bridge, '');
    await _save(tester);
    expect((rig.puts.single.body as Map)['rotator_max_angle_deg'], 90);
  });

  testWidgets('a settle time that is no such time goes back to the one before', (
    tester,
  ) async {
    await _pump(tester, FakeSectionRig({'rig-setup': _held}));
    await _type(tester, _settle, '500');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(_text(tester, _settle), '9');
  });

  testWidgets('a rig too old for these settings says so', (tester) async {
    await _pump(tester, FakeSectionRig({}));
    expect(find.textContaining('Your rig needs newer software'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });
}

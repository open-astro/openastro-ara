import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/alpacabridge_setup.dart';
import 'package:openastroara/widgets/alpacabridge_setup/alpacabridge_driver_form.dart';

BridgeDriver _driver() => BridgeDriver.fromJson({
  'vendor': 'acme',
  'deviceType': 'telescope',
  'displayName': 'Acme mount',
  'vendorLabel': 'Acme',
  'available': true,
  'fields': [
    {
      'key': 'connectionType',
      'type': 'string',
      'default': 'serial',
      'required': true,
      'secret': false,
      'role': 'Discriminator',
      'enum': ['serial', 'network'],
    },
    {
      'key': 'portPath',
      'type': 'string',
      'default': '',
      'required': true,
      'secret': false,
      'role': 'PortPath',
      'appliesWhen': {'key': 'connectionType', 'value': 'serial'},
    },
    {
      'key': 'password',
      'type': 'string',
      'default': '',
      'required': false,
      'secret': true,
      'role': 'Secret',
    },
    {
      'key': 'meshAlignment',
      'type': 'futuretype',
      'default': 'off',
      'required': false,
      'secret': false,
      'role': 'Plain',
    },
  ],
});

Future<List<(Map<String, Object?>, Map<String, String>)>> _pump(
  WidgetTester tester,
) async {
  final sent = <(Map<String, Object?>, Map<String, String>)>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AlpacaBridgeDriverForm(
          driver: _driver(),
          onSubmit: (v, s) => sent.add((v, s)),
        ),
      ),
    ),
  );
  return sent;
}

void main() {
  testWidgets('a secret field is obscured', (tester) async {
    await _pump(tester);
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const Key('form-field-password')),
              matching: find.byType(TextField),
            ),
          )
          .obscureText,
      isTrue,
    );
  });

  testWidgets(
    'an unknown field type falls back to a plain text field holding its default',
    (tester) async {
      await _pump(tester);
      final tf = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const Key('form-field-meshAlignment')),
          matching: find.byType(TextField),
        ),
      );
      expect(tf.controller!.text, 'off');
      expect(tf.obscureText, isFalse);
    },
  );

  testWidgets(
    'a required field blocks Add until it is filled, then the secret goes out separately from the values',
    (tester) async {
      final sent = await _pump(tester);
      await tester.tap(find.byKey(const Key('form-submit')));
      await tester.pump();
      expect(sent, isEmpty, reason: 'portPath is required and empty');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('form-field-portPath')),
          matching: find.byType(TextField),
        ),
        '/dev/ttyUSB0',
      );
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('form-field-password')),
          matching: find.byType(TextField),
        ),
        'hunter2',
      );
      await tester.tap(find.byKey(const Key('form-submit')));
      await tester.pump();
      expect(sent.single.$1['portPath'], '/dev/ttyUSB0');
      expect(
        sent.single.$1.containsKey('password'),
        isFalse,
        reason: 'secrets travel in their own map',
      );
      expect(sent.single.$2, {'password': 'hunter2'});
    },
  );

  testWidgets('an enum field with no default sends the value it shows', (
    tester,
  ) async {
    final sent = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlpacaBridgeDriverForm(
            driver: BridgeDriver.fromJson({
              'vendor': 'acme',
              'deviceType': 'focuser',
              'displayName': 'Acme focuser',
              'vendorLabel': 'Acme',
              'available': true,
              'fields': [
                {
                  'key': 'baudRate',
                  'type': 'string',
                  'required': true,
                  'secret': false,
                  'role': 'Plain',
                  'enum': ['9600', '115200'],
                },
              ],
            }),
            onSubmit: (v, _) => sent.add(v),
          ),
        ),
      ),
    );
    expect(find.text('9600'), findsWidgets);
    await tester.tap(find.byKey(const Key('form-submit')));
    await tester.pump();
    expect(find.text('Required'), findsNothing);
    expect(sent.single['baudRate'], '9600');
  });

  testWidgets('a number of a driver takes a decimal comma, a whole one says no', (
    tester,
  ) async {
    final sent = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlpacaBridgeDriverForm(
            driver: BridgeDriver.fromJson({
              'vendor': 'acme',
              'deviceType': 'focuser',
              'displayName': 'Acme focuser',
              'vendorLabel': 'Acme',
              'available': true,
              'fields': [
                for (final (key, type) in [
                  ('stepSize', 'double'),
                  ('maxStep', 'int'),
                ])
                  {
                    'key': key,
                    'type': type,
                    if (key == 'maxStep') 'default': 60000,
                    'required': false,
                    'secret': false,
                    'role': 'Plain',
                  },
              ],
            }),
            onSubmit: (v, _) => sent.add(v),
          ),
        ),
      ),
    );
    Future<void> type(String key, String text) async {
      await tester.enterText(
        find.descendant(
          of: find.byKey(Key('form-field-$key')),
          matching: find.byType(TextField),
        ),
        text,
      );
      await tester.pump();
    }

    await type('stepSize', '2,5');
    await type('maxStep', '1,5');
    expect(find.text('Enter a number.'), findsNothing);
    expect(find.text('Enter a whole number.'), findsOneWidget);
    // The form waits, and keeps the number that was there.
    await tester.tap(find.byKey(const Key('form-submit')));
    await tester.pump();
    expect(sent, isEmpty);
    expect(find.text('Enter a whole number.'), findsOneWidget);
    await type('maxStep', '15');
    expect(find.text('Enter a whole number.'), findsNothing);
    await tester.tap(find.byKey(const Key('form-submit')));
    await tester.pump();
    expect(sent.single['stepSize'], 2.5);
    expect(sent.single['maxStep'], 15);
  });

  testWidgets('a number of a driver that nobody sees holds nothing', (
    tester,
  ) async {
    final sent = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlpacaBridgeDriverForm(
            driver: BridgeDriver.fromJson({
              'vendor': 'acme',
              'deviceType': 'focuser',
              'displayName': 'Acme focuser',
              'vendorLabel': 'Acme',
              'available': true,
              'fields': [
                {
                  'key': 'limited',
                  'type': 'bool',
                  'default': true,
                  'required': false,
                  'secret': false,
                  'role': 'Plain',
                },
                {
                  'key': 'maxStep',
                  'type': 'int',
                  'default': 60000,
                  'required': true,
                  'secret': false,
                  'role': 'Plain',
                  'appliesWhen': {'key': 'limited', 'value': true},
                },
              ],
            }),
            onSubmit: (v, _) => sent.add(v),
          ),
        ),
      ),
    );
    final text = find.descendant(
      of: find.byKey(const Key('form-field-maxStep')),
      matching: find.byType(TextField),
    );
    final submit = find.byKey(const Key('form-submit'));
    // Empty is an answer the form refuses by itself; unreadable text says why.
    await tester.enterText(text, '');
    await tester.tap(submit);
    await tester.pump();
    expect(find.text('Required'), findsOneWidget);
    await tester.enterText(text, '60,00');
    await tester.pump();
    expect(find.text('Enter a whole number.'), findsOneWidget);
    await tester.tap(submit);
    await tester.pump();
    expect(sent, isEmpty);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(submit);
    await tester.pump();
    expect(sent.single, {'limited': false});
  });
}

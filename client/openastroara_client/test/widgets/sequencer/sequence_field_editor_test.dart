import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/models/sequence/condition_catalog.dart';
import 'package:openastroara/models/sequence/instruction_catalog.dart';
import 'package:openastroara/models/sequence/nina_dom.dart';
import 'package:openastroara/models/sequence/trigger_catalog.dart';
import 'package:openastroara/models/sequence/sequence_summary.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/filter_wheel_status.dart';
import 'package:openastroara/models/switch_device.dart';
import 'package:openastroara/state/equipment/filter_wheel_state.dart';
import 'package:openastroara/state/equipment/switch_state.dart';
import 'package:openastroara/state/settings/filter_wheel_labels_state.dart';
import 'package:openastroara/state/sequencer/sequence_editor_state.dart';
import 'package:openastroara/widgets/sequencer/sequence_field_editor.dart';

Map<String, dynamic> _node(String type) => instructionForType(type)!.build();
const _waitSpan =
    'OpenAstroAra.Sequencer.SequenceItem.Utility.WaitForTimeSpan, OpenAstroAra.Sequencer';
const _startGuiding =
    'OpenAstroAra.Sequencer.SequenceItem.Guider.StartGuiding, OpenAstroAra.Sequencer';
const _setTracking =
    'OpenAstroAra.Sequencer.SequenceItem.Telescope.SetTracking, OpenAstroAra.Sequencer';
const _takeExposure =
    'OpenAstroAra.Sequencer.SequenceItem.Imaging.TakeExposure, OpenAstroAra.Sequencer';
const _slew =
    'OpenAstroAra.Sequencer.SequenceItem.Telescope.SlewScopeToRaDec, OpenAstroAra.Sequencer';
const _switchFilter =
    'OpenAstroAra.Sequencer.SequenceItem.FilterWheel.SwitchFilter, OpenAstroAra.Sequencer';
const _setSwitch =
    'OpenAstroAra.Sequencer.SequenceItem.Switch.SetSwitchValue, OpenAstroAra.Sequencer';
const _altitude =
    'OpenAstroAra.Sequencer.Conditions.AltitudeCondition, OpenAstroAra.Sequencer';

SequenceDetail _detailWith(String type) => SequenceDetail(
      id: 's',
      body: {
        r'$type':
            'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'root',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [_node(type)],
        },
      },
    );

// root → [WaitForTimeSpan, StartGuiding, SetTracking, TakeExposure]
SequenceDetail sampleDetail() => SequenceDetail(
  id: 's',
  body: {
    r'$type': 'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
    'Name': 'root',
    'Items': {
      r'$type': itemsWrapperType,
      r'$values': [
        _node(_waitSpan),
        _node(_startGuiding),
        _node(_setTracking),
        _node(_takeExposure),
      ],
    },
  },
);

Future<ProviderContainer> _pump(
  WidgetTester tester, {
  SequenceDetail? detail,
  NodePath? select,
  bool connectedWheel = false,
  List<SwitchDevice>? switches,
  bool switchListFails = false,
  Locale locale = const Locale('en'),
}) async {
  final container = ProviderContainer(
    overrides: [
      filterWheelLabelsProvider.overrideWith(_DefaultLabels.new),
      if (connectedWheel) filterWheelProvider.overrideWith(_ConnectedWheel.new),
      if (switches != null)
        switchListProvider.overrideWith(() => _KnownSwitches(switches)),
      if (switchListFails) switchListProvider.overrideWith(_FailedSwitches.new),
    ],
  );
  addTearDown(container.dispose);
  if (detail != null) {
    container.read(sequenceEditorProvider.notifier).load(detail);
    if (select != null) {
      container.read(sequenceEditorProvider.notifier).select(select);
    }
  }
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
  return container;
}

/// The reference wheel (§46.2) as the rig would serve it: L R G B Hα OIII SII
/// and one empty slot.
class _DefaultLabels extends FilterWheelLabelsNotifier {
  @override
  LoadedSection<FilterWheelLabels> build() => LoadedSection(
    value: FilterWheelLabels(
      labels: const ['L', 'R', 'G', 'B', 'Hα', 'OIII', 'SII', ''],
    ),
    source: SectionSource.rig,
  );
}

/// A connected wheel reporting AlpacaBridge names that differ from the default
/// slot labels (`Luminance` for `L`, `Ha` for `Hα`).
class _ConnectedWheel extends FilterWheelNotifier {
  @override
  Future<FilterWheelStatus?> build() async => FilterWheelStatus(
        deviceId: 'ZWO_EFW_0',
        name: 'ZWO EFW',
        connectionState: EquipmentConnectionState.connected,
        runtimeState: 'idle',
        currentSlot: 0,
        slots: [
          for (final (i, n) in const ['Luminance', 'Red', 'Green', 'Blue', 'Ha', 'OIII', 'SII']
              .indexed)
            FilterSlot(position: i, name: n, focusOffset: 0),
        ],
      );
}

/// The daemon's switch list (`GET /equipment/switch`) as a fixed set, so the
/// SetSwitchValue picker can be driven without a server.
class _KnownSwitches extends SwitchListNotifier {
  _KnownSwitches(this._switches);
  final List<SwitchDevice> _switches;
  @override
  Future<List<SwitchDevice>> build() async => _switches;
}

/// A switch list whose fetch failed.
class _FailedSwitches extends SwitchListNotifier {
  @override
  Future<List<SwitchDevice>> build() async => throw StateError('daemon down');
}

SwitchPort _port(
  int id,
  String name, {
  bool canWrite = true,
  double max = 1,
  int? place,
}) =>
    SwitchPort(
      id: id,
      name: name,
      value: 0,
      min: 0,
      max: max,
      canWrite: canWrite,
      writableIndex: place,
    );

// PowerBox #0: two writable ports around a read-only one, so a port's writable
// index (what SwitchIndex stores) differs from its ASCOM id. RelayBox #3: one
// unnamed writable port.
final _hubs = [
  SwitchDevice(
    deviceId: 'pb',
    alpacaDeviceNumber: 0,
    name: 'PowerBox',
    connectionState: SwitchConnectionState.connected,
    ports: [
      _port(0, 'Dew A'),
      _port(1, 'Input V', canWrite: false, max: 15),
      _port(2, 'Dew B', max: 255),
    ],
  ),
  SwitchDevice(
    deviceId: 'rb',
    alpacaDeviceNumber: 3,
    name: 'RelayBox',
    connectionState: SwitchConnectionState.connected,
    ports: [_port(0, '')],
  ),
];

/// A one-instruction sequence holding a SetSwitchValue with the given stored
/// AlpacaDeviceNumber / SwitchIndex (a sequence saved before the picker).
SequenceDetail _setSwitchWith({required int device, required int index}) =>
    SequenceDetail(
      id: 's',
      body: {
        r'$type': 'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'root',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {
              ..._node(_setSwitch),
              'AlpacaDeviceNumber': device,
              'SwitchIndex': index,
            },
          ],
        },
      },
    );

Map<String, dynamic> _nodeAt(ProviderContainer c, NodePath p) =>
    nodeAt(c.read(sequenceEditorProvider)!.body, p)!;

/// Whether the `/cond/0/Hours` field's underlying `TextField` is disabled — the
/// direct signal that the field is non-interactive (keyboard included), not just
/// dimmed. `_FieldControl` sets `enabled: false` on the input when its
/// `enabledWhen` predicate is false.
bool _hoursDisabled(WidgetTester tester) {
  final field = tester.widget<TextField>(find.descendant(
    of: find.byKey(const ValueKey('/cond/0/Hours')),
    matching: find.byType(TextField),
  ));
  return field.enabled == false;
}

void main() {
  testWidgets('placeholder when nothing is selected', (tester) async {
    await _pump(tester, detail: sampleDetail());
    expect(find.text('Select an instruction to edit its settings.'), findsOneWidget);
  });

  testWidgets('edits a number field back into the body', (tester) async {
    // WaitForTimeSpan has exactly one editable field (Time, number).
    final c = await _pump(tester, detail: sampleDetail(), select: const [0]);
    expect(find.text('Wait (duration)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '45');
    await tester.pump();
    expect(_nodeAt(c, [0])['Time'], 45.0);
  });

  group('value fields only accept what their keyboard implies', () {
    Finder fieldFor(String key) => find.descendant(
          of: find.byKey(ValueKey('3/$key')),
          matching: find.byType(TextField),
        );

    testWidgets('a decimal field drops letters but keeps digits and the point',
        (tester) async {
      // TakeExposure's ExposureTime is an unbounded number → the plain value
      // field (not the min/max-clamped _NumField).
      await _pump(tester, detail: sampleDetail(), select: const [3]);
      await tester.enterText(fieldFor('ExposureTime'), '1a2.3x');
      await tester.pump();
      expect(tester.widget<TextField>(fieldFor('ExposureTime')).controller!.text,
          '12.3');
    });

    testWidgets('an integer field joins no digits around a decimal sign',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const [3]);
      final gain = fieldFor('Gain');
      String shown() => tester.widget<TextField>(gain).controller!.text;
      await tester.enterText(gain, '120');
      await tester.pump();
      for (final text in ['1,5', '1.5']) {
        await tester.enterText(gain, text);
        await tester.pump();
        expect(shown(), text);
        expect(_nodeAt(c, [3])['Gain'], 120, reason: 'no 15 from "$text"');
      }
      // Left as it is, the field shows what the plan holds.
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(shown(), '120');
    });

    testWidgets('a decimal comma is a decimal sign, and stays as typed',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const [3]);
      final exposure = fieldFor('ExposureTime');
      for (final (text, seconds) in [
        ('2', 2.0),
        ('2,', 2.0),
        ('2,5', 2.5),
        ('0,75', 0.75),
        ('1,000', 1000.0),
      ]) {
        await tester.enterText(exposure, text);
        await tester.pump();
        expect(_nodeAt(c, [3])['ExposureTime'], seconds, reason: text);
        expect(tester.widget<TextField>(exposure).controller!.text, text);
      }
    });

    testWidgets('a light level in ADU has thousands', (tester) async {
      const skyFlat =
          'OpenAstroAra.Sequencer.SequenceItem.FlatDevice.SkyFlats, OpenAstroAra.Sequencer';
      final c = await _pump(tester, detail: _detailWith(skyFlat), select: const [0]);
      for (final (field, text, value) in [
        ('TargetAdu', '24,500', 24500.0),
        ('StopAtMaxAdu', '48,000', 48000.0),
        ('StopAtMinAdu', '4,500', 4500.0),
        ('MinExposureSec', '1,125', 1.125),
      ]) {
        final box = find.descendant(
          of: find.byKey(ValueKey('0/$field')),
          matching: find.byType(TextField),
        );
        await tester.ensureVisible(box);
        await tester.enterText(box, text);
        await tester.pump();
        expect(_nodeAt(c, [0])[field], value, reason: field);
      }
    });

    for (final (step, field) in [
      ('Platesolving.CenterAndRotate', 'PositionAngle'),
      ('Rotator.MoveRotatorMechanical', 'MechanicalPosition'),
      ('Camera.CoolCamera', 'Temperature'),
    ]) {
      testWidgets('$field has no thousands', (tester) async {
        final c = await _pump(
          tester,
          detail: _detailWith(
            'OpenAstroAra.Sequencer.SequenceItem.$step, OpenAstroAra.Sequencer',
          ),
          select: const [0],
        );
        for (final (text, value) in [
          ('45,1', 45.1),
          ('45,125', 45.125),
          ('-45,125', -45.125),
        ]) {
          await tester.enterText(
            find.descendant(
              of: find.byKey(ValueKey('0/$field')),
              matching: find.byType(TextField),
            ),
            text,
          );
          await tester.pump();
          expect(_nodeAt(c, [0])[field], value, reason: text);
        }
      });
    }
  });

  testWidgets('the Annotation note field grows to multiple lines',
      (tester) async {
    await _pump(tester,
        detail: _detailWith(
            'OpenAstroAra.Sequencer.SequenceItem.Utility.Annotation, OpenAstroAra.Sequencer'),
        select: const [0]);
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.maxLines, isNull, reason: 'null maxLines = grows with text');
    expect(field.inputFormatters, isNull, reason: 'free text is not filtered');
  });

  testWidgets('toggles a boolean field', (tester) async {
    final c = await _pump(tester, detail: sampleDetail(), select: const [1]);
    expect(_nodeAt(c, [1])['ForceCalibration'], false);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(_nodeAt(c, [1])['ForceCalibration'], true);
  });

  testWidgets('changes an int-enum dropdown', (tester) async {
    final c = await _pump(tester, detail: sampleDetail(), select: const [2]);
    expect(_nodeAt(c, [2])['TrackingMode'], 0); // Sidereal
    await tester.tap(find.text('Sidereal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lunar').last);
    await tester.pumpAndSettle();
    expect(_nodeAt(c, [2])['TrackingMode'], 1); // Lunar
  });

  testWidgets('an out-of-range enum value clamps to null (no Flutter assertion)',
      (tester) async {
    // A body saved with a now-removed TrackingMode variant (99).
    final detail = SequenceDetail(
      id: 's',
      body: {
        r'$type':
            'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
        'Name': 'root',
        'Items': {
          r'$type': itemsWrapperType,
          r'$values': [
            {..._node(_setTracking), 'TrackingMode': 99},
          ],
        },
      },
    );
    await _pump(tester, detail: detail, select: const [0]);
    expect(tester.takeException(), isNull); // would assert if value not clamped
  });

  testWidgets('renders a string-enum dropdown + the binning X×Y editor',
      (tester) async {
    await _pump(tester, detail: sampleDetail(), select: const [3]); // TakeExposure
    expect(find.text('Take Exposure'), findsOneWidget);
    expect(find.text('LIGHT'), findsOneWidget); // ImageType dropdown value
    // Binning now has an inline X × Y editor (no placeholder).
    expect(find.text('×'), findsOneWidget);
    expect(find.textContaining('advanced field'), findsNothing);
  });

  testWidgets('editing binning X writes the whole BinningMode map back',
      (tester) async {
    final c = await _pump(tester, detail: sampleDetail(), select: const [3]);
    await tester.enterText(find.byKey(const Key('Binning_x')), '2');
    await tester.pump();
    final binning = _nodeAt(c, [3])['Binning'] as Map;
    expect(binning['X'], 2);
    expect(binning['Y'], 1); // other axis preserved
    expect(binning[r'$type'], contains('BinningMode')); // $type preserved
  });

  testWidgets('editing binning Y writes only the Y axis', (tester) async {
    final c = await _pump(tester, detail: sampleDetail(), select: const [3]);
    await tester.enterText(find.byKey(const Key('Binning_y')), '3');
    await tester.pump();
    final binning = _nodeAt(c, [3])['Binning'] as Map;
    expect(binning['Y'], 3);
    expect(binning['X'], 1); // X axis untouched
  });

  group('coordinates editor (Slew RA/Dec)', () {
    testWidgets('edits RA hours and a Dec seconds (int + double) in place',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      expect(find.text('RA'), findsOneWidget);
      expect(find.text('Dec'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('Coordinates_ra_h')), '12');
      await tester.pump();
      await tester.enterText(find.byKey(const Key('Coordinates_dec_s')), '30.5');
      await tester.pump();

      final coords = _nodeAt(c, [0])['Coordinates'] as Map;
      expect(coords['RAHours'], 12);
      expect(coords['DecSeconds'], 30.5);
      expect(coords['RAMinutes'], 0); // untouched components preserved
      expect(coords[r'$type'], contains('InputCoordinates'));
    });

    testWidgets('RA hours clamps to 23 and corrects the field', (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      await tester.enterText(find.byKey(const Key('Coordinates_ra_h')), '99');
      await tester.pump();
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['RAHours'], 23);
      final f = tester.widget<TextField>(find.descendant(
          of: find.byKey(const Key('Coordinates_ra_h')), matching: find.byType(TextField)));
      expect(f.controller!.text, '23');
    });

    testWidgets('Dec at 90° forces minutes/seconds to 0 (pole boundary)',
        (tester) async {
      // Start at 89°30' so the cross-field rule has something to zero.
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {
            r'$type': itemsWrapperType,
            r'$values': [
              {..._node(_slew), 'Coordinates': {
                ...?(_node(_slew)['Coordinates'] as Map?)?.cast<String, dynamic>(),
                'DecDegrees': 89, 'DecMinutes': 30,
              }},
            ],
          },
        },
      );
      final c = await _pump(tester, detail: detail, select: const [0]);
      await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '90');
      await tester.pump();
      final coords = _nodeAt(c, [0])['Coordinates'] as Map;
      expect(coords['DecDegrees'], 90);
      expect(coords['DecMinutes'], 0); // zeroed at the pole
      expect(coords['DecSeconds'], 0.0);
      // ...and the minutes/seconds fields are now disabled to show the constraint.
      final decM = tester.widget<TextField>(find.descendant(
          of: find.byKey(const Key('Coordinates_dec_m')), matching: find.byType(TextField)));
      expect(decM.enabled, isFalse);
    });

    testWidgets('a second decimal sign makes no number of it: the last one stays',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      final dec = find.byKey(const Key('Coordinates_dec_s'));
      String shown() => tester
          .widget<TextField>(
              find.descendant(of: dec, matching: find.byType(TextField)))
          .controller!
          .text;
      await tester.enterText(dec, '30.5'); // valid
      await tester.pump();
      for (final text in ['30.5.', '30.5.1', '30,5,1']) {
        await tester.enterText(dec, text);
        await tester.pump();
        expect(shown(), text);
        expect((_nodeAt(c, [0])['Coordinates'] as Map)['DecSeconds'], 30.5);
      }
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      expect(shown(), '30.5');
    });

    testWidgets('the seconds take a decimal comma, and typing goes on behind it',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      final dec = find.byKey(const Key('Coordinates_dec_s'));
      for (final (text, seconds) in [
        ('3', 3.0),
        ('30', 30.0),
        ('30,', 30.0),
        ('30,2', 30.2),
        ('30,25', 30.25),
      ]) {
        await tester.enterText(dec, text);
        await tester.pump();
        expect((_nodeAt(c, [0])['Coordinates'] as Map)['DecSeconds'], seconds);
        final f = tester.widget<TextField>(
            find.descendant(of: dec, matching: find.byType(TextField)));
        expect(f.controller!.text, text, reason: 'not rewritten mid-way');
      }
    });

    testWidgets('the seconds of a coordinate have no thousands', (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      for (final (key, field) in [('ra_s', 'RASeconds'), ('dec_s', 'DecSeconds')]) {
        final box = find.byKey(Key('Coordinates_$key'));
        for (var i = 1; i <= '17,312'.length; i++) {
          await tester.enterText(box, '17,312'.substring(0, i));
          await tester.pump();
        }
        expect((_nodeAt(c, [0])['Coordinates'] as Map)[field], 17.312);
        expect(
          tester
              .widget<TextField>(
                  find.descendant(of: box, matching: find.byType(TextField)))
              .controller!
              .text,
          '17,312',
        );
      }
    });

    testWidgets('a trailing decimal point does not snap the field mid-edit',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      final dec = find.byKey(const Key('Coordinates_dec_s'));
      await tester.enterText(dec, '30.5');
      await tester.pump();
      // Backspace to '30.' (mid-edit) — that is 30, and stays as typed.
      await tester.enterText(dec, '30.');
      await tester.pump();
      final f = tester.widget<TextField>(
          find.descendant(of: dec, matching: find.byType(TextField)));
      expect(f.controller!.text, '30.'); // field left as-is
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['DecSeconds'], 30.0);
    });

    testWidgets('an out-of-range loaded seconds value displays clamped (not 60)',
        (tester) async {
      // A server body with 59.9995 must NOT display as a rounded-up "60".
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {
            r'$type': itemsWrapperType,
            r'$values': [
              {..._node(_slew), 'Coordinates': {
                ...?(_node(_slew)['Coordinates'] as Map?)?.cast<String, dynamic>(),
                'DecSeconds': 59.9995,
              }},
            ],
          },
        },
      );
      final c = await _pump(tester, detail: detail, select: const [0]);
      final f = tester.widget<TextField>(find.descendant(
          of: find.byKey(const Key('Coordinates_dec_s')), matching: find.byType(TextField)));
      expect(f.controller!.text, '59.999'); // displayed in range
      // The model stays verbatim until the user actually edits it.
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['DecSeconds'], 59.9995);
    });

    testWidgets('an ordinary decimal (30.3) is not corrupted by truncation',
        (tester) async {
      // 30.3 is stored as 30.2999…; a naive *1000-floor would show '30.299'.
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      final dec = find.byKey(const Key('Coordinates_dec_s'));
      await tester.enterText(dec, '30.3');
      await tester.pump(); // commit → rebuild → didUpdateWidget reformats
      final f = tester.widget<TextField>(
          find.descendant(of: dec, matching: find.byType(TextField)));
      expect(f.controller!.text, '30.3'); // not '30.299'
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['DecSeconds'], 30.3);
    });

    testWidgets('an in-range value truncates (not rounds) on display', (tester) async {
      // 29.9995 must show '29.999', not a rounded-up '30'.
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {
            r'$type': itemsWrapperType,
            r'$values': [
              {..._node(_slew), 'Coordinates': {
                ...?(_node(_slew)['Coordinates'] as Map?)?.cast<String, dynamic>(),
                'DecSeconds': 29.9995,
              }},
            ],
          },
        },
      );
      await _pump(tester, detail: detail, select: const [0]);
      final f = tester.widget<TextField>(find.descendant(
          of: find.byKey(const Key('Coordinates_dec_s')), matching: find.byType(TextField)));
      expect(f.controller!.text, '29.999');
    });

    testWidgets('the ± toggle flips NegativeDec', (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['NegativeDec'], false);
      await tester.tap(find.text('+')); // currently positive
      await tester.pump();
      expect((_nodeAt(c, [0])['Coordinates'] as Map)['NegativeDec'], true);
    });

    testWidgets('a negative declination is written signed (NINA shape) and shown unsigned',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_slew), select: const [0]);
      await tester.enterText(find.byKey(const Key('Coordinates_dec_d')), '5');
      await tester.pump();
      await tester.tap(find.text('+'));
      await tester.pump();
      final coords = _nodeAt(c, [0])['Coordinates'] as Map;
      expect(coords['NegativeDec'], true);
      expect(coords['DecDegrees'], -5, reason: 'the daemon subtracts M/S from a SIGNED DecDegrees');
      final f = tester.widget<TextField>(find.descendant(
          of: find.byKey(const Key('Coordinates_dec_d')), matching: find.byType(TextField)));
      expect(f.controller!.text, '5', reason: 'the field shows the magnitude; the sign is the toggle');
    });
  });

  testWidgets('binning 0 snaps to 1 in both model and field', (tester) async {
    final c = await _pump(tester, detail: sampleDetail(), select: const [3]);
    await tester.enterText(find.byKey(const Key('Binning_x')), '0');
    await tester.pump();
    expect((_nodeAt(c, [3])['Binning'] as Map)['X'], 1); // model clamped
    final field = tester.widget<TextField>(find.descendant(
      of: find.byKey(const Key('Binning_x')),
      matching: find.byType(TextField),
    ));
    expect(field.controller!.text, '1'); // displayed text corrected (no divergence)
  });

  group('container Name editor', () {
    testWidgets('a selected container shows a Name field, no "No settings" line',
        (tester) async {
      // The root SequentialContainer (named "root") is selected.
      await _pump(tester, detail: sampleDetail(), select: const []);
      expect(find.text('Name'), findsOneWidget); // the field label
      expect(find.byKey(const Key('container_name')), findsOneWidget);
      expect(find.text('No settings — this instruction runs as-is.'), findsNothing);
    });

    testWidgets('editing the Name writes it back to the container and goes dirty',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      await tester.enterText(find.byKey(const Key('container_name')), 'Lights');
      await tester.pump();
      expect(_nodeAt(c, const [])['Name'], 'Lights');
      expect(c.read(sequenceEditorProvider)!.isDirty, isTrue);
    });

    testWidgets('a leaf instruction has no Name editor', (tester) async {
      // StartGuiding (index 1) is a leaf with a boolean field, not a Name.
      await _pump(tester, detail: sampleDetail(), select: const [1]);
      expect(find.text('Name'), findsNothing);
    });

    testWidgets('reflects an external Name change for the still-selected container',
        (tester) async {
      // The field owns a controller + didUpdateWidget so an external mutation
      // (e.g. a future undo/redo) of the same node's Name updates the display.
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).setNodeField(const [], 'Name', 'Renamed externally');
      await tester.pump();
      final field = tester.widget<TextField>(find.byKey(const Key('container_name')));
      expect(field.controller!.text, 'Renamed externally');
    });
  });

  group('container conditions editor', () {
    testWidgets('shows the Conditions header and empty state for a bare container',
        (tester) async {
      await _pump(tester, detail: sampleDetail(), select: const []);
      expect(find.text('Conditions'), findsOneWidget);
      expect(find.text('No loop conditions — the container runs once.'), findsOneWidget);
    });

    testWidgets('adding a Loop condition via the menu appends it to the body',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      // Tooltip-scoped: the Triggers section has its own add button too.
      await tester.tap(find.byTooltip('Add condition'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Loop (iterations)').last);
      await tester.pumpAndSettle();
      final conditions = conditionsOf(_nodeAt(c, const []));
      expect(conditions, hasLength(1));
      expect(conditions.single[r'$type'], contains('LoopCondition'));
      expect(conditions.single['Iterations'], 2); // catalog default
      expect(find.text('No loop conditions — the container runs once.'), findsNothing);
    });

    testWidgets('editing a condition field writes via setConditionFieldOn',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addConditionTo(
          const [],
          conditionForType(
              'OpenAstroAra.Sequencer.Conditions.LoopCondition, OpenAstroAra.Sequencer')!);
      await tester.pump();
      // Iterations is a bounded (min 1) field → a clamped _NumField (TextField).
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('/cond/0/Iterations')),
          matching: find.byType(TextField),
        ),
        '15',
      );
      await tester.pump();
      expect(conditionsOf(_nodeAt(c, const [])).single['Iterations'], 15);
    });

    testWidgets('a bounded condition field clamps the entry (Minutes max 59)',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addConditionTo(
          const [],
          conditionForType(
              'OpenAstroAra.Sequencer.Conditions.TimeSpanCondition, OpenAstroAra.Sequencer')!);
      await tester.pump();
      final minutes = find.descendant(
        of: find.byKey(const ValueKey('/cond/0/Minutes')),
        matching: find.byType(TextField),
      );
      await tester.enterText(minutes, '99');
      await tester.pump();
      expect(conditionsOf(_nodeAt(c, const [])).single['Minutes'], 59); // clamped
      // and the displayed text was corrected to the clamped value
      expect(tester.widget<TextField>(minutes).controller!.text, '59');
    });

    testWidgets('TimeCondition When dropdown sets a sky-event provider',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addConditionTo(
          const [],
          conditionForType(
              'OpenAstroAra.Sequencer.Conditions.TimeCondition, OpenAstroAra.Sequencer')!);
      await tester.pump();
      expect(find.text('Custom time'), findsOneWidget); // default provider label
      await tester.tap(find.text('Custom time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Civil Dusk').last);
      await tester.pumpAndSettle();
      final provider = conditionsOf(_nodeAt(c, const [])).single['SelectedProvider'];
      expect(provider, isA<Map>());
      expect((provider as Map)[r'$type'], contains('CivilDuskProvider'));
      // After the write-back rebuild, the controlled dropdown reflects the new
      // selection (a FormField.initialValue would have stuck on 'Custom time').
      expect(find.text('Civil Dusk'), findsOneWidget);
      expect(find.text('Custom time'), findsNothing);
      // …and the now-inert H/M/S fields are truly disabled (enabled:false), so a
      // greyed field can't be edited via keyboard focus on desktop — not just dimmed.
      expect(_hoursDisabled(tester), isTrue);
    });

    testWidgets('TimeCondition H/M/S are enabled in Custom-time mode',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addConditionTo(
          const [],
          conditionForType(
              'OpenAstroAra.Sequencer.Conditions.TimeCondition, OpenAstroAra.Sequencer')!);
      await tester.pump();
      // Default is Custom time (null provider) → H/M/S editable (enabled).
      expect(_hoursDisabled(tester), isFalse);
    });

    testWidgets("the two safety loops of an imported plan have a name, in the app's language",
        (tester) async {
      Map<String, dynamic> loop(String type) => {
        r'$type': 'OpenAstroAra.Sequencer.Conditions.$type, OpenAstroAra.Sequencer',
        'Parent': null,
      };
      final detail = SequenceDetail(id: 's', body: {
        ...sampleDetail().body,
        'Conditions': {
          r'$type': conditionsWrapperType,
          r'$values': [loop('SafetyMonitorCondition'), loop('LoopWhileUnsafe')],
        },
      });
      for (final (locale, safe, unsafe) in const [
        (Locale('en'), 'Loop While Safe', 'Loop While Unsafe'),
        (Locale('pt', 'BR'), 'Repetir enquanto seguro', 'Repetir enquanto inseguro'),
      ]) {
        await _pump(tester, detail: detail, select: const [], locale: locale);
        await tester.pumpAndSettle();
        expect(find.text(safe), findsOneWidget);
        expect(find.text(unsafe), findsOneWidget);
      }
    });

    testWidgets('removing a condition deletes it from the body', (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addConditionTo(
          const [],
          conditionForType(
              'OpenAstroAra.Sequencer.Conditions.LoopCondition, OpenAstroAra.Sequencer')!);
      await tester.pump();
      expect(conditionsOf(_nodeAt(c, const [])), hasLength(1));
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      expect(conditionsOf(_nodeAt(c, const [])), isEmpty);
    });
  });

  group('altitude condition WaitLoopData editor', () {
    Future<ProviderContainer> pumpAltitude(WidgetTester tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c
          .read(sequenceEditorProvider.notifier)
          .addConditionTo(const [], conditionForType(_altitude)!);
      await tester.pump();
      return c;
    }

    Map<String, dynamic> data(ProviderContainer c) =>
        conditionsOf(_nodeAt(c, const [])).single['Data'] as Map<String, dynamic>;

    testWidgets('renders the comparator/offset/coordinates controls', (tester) async {
      await pumpAltitude(tester);
      expect(find.byKey(const Key('Data_comparator')), findsOneWidget);
      expect(find.byKey(const Key('Data_offset')), findsOneWidget);
      expect(find.byKey(const Key('Data_coords_ra_h')), findsOneWidget);
    });

    testWidgets('picking a comparator writes Data.Comparator', (tester) async {
      final c = await pumpAltitude(tester);
      expect(data(c)['Comparator'], 1); // AltitudeCondition default = LessThan
      await tester.tap(find.byKey(const Key('Data_comparator')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Greater than (>)').last);
      await tester.pumpAndSettle();
      expect(data(c)['Comparator'], 3);
    });

    testWidgets('a double-typed comparator (1.0) is read, not defaulted to 3',
        (tester) async {
      // A serializer that emits the enum as 1.0 must still read as LessThan (1),
      // not silently coerce to GreaterThan (an `is int` check would miss it).
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {r'$type': itemsWrapperType, r'$values': <Map<String, dynamic>>[]},
          'Conditions': {
            r'$type': conditionsWrapperType,
            r'$values': [
              {
                ...conditionForType(_altitude)!.build(),
                'Data': {
                  ...conditionForType(_altitude)!.build()['Data'] as Map<String, dynamic>,
                  'Comparator': 1.0,
                },
              },
            ],
          },
        },
      );
      await _pump(tester, detail: detail, select: const []);
      expect(find.text('Less than (<)'), findsOneWidget); // read as 1, not 3
    });

    testWidgets('editing the offset writes Data.Offset (signed)', (tester) async {
      final c = await pumpAltitude(tester);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('Data_offset')),
          matching: find.byType(TextField),
        ),
        '-12.5',
      );
      await tester.pump();
      expect(data(c)['Offset'], -12.5);
    });

    testWidgets('the offset clamps to the ±90° altitude domain', (tester) async {
      final c = await pumpAltitude(tester);
      final field = find.descendant(
        of: find.byKey(const Key('Data_offset')),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '-200');
      await tester.pump();
      expect(data(c)['Offset'], -90.0); // clamped to the lower bound
      expect(tester.widget<TextField>(field).controller!.text, '-90');
    });

    testWidgets('a partial "-" offset entry commits nothing (model unchanged)',
        (tester) async {
      final c = await pumpAltitude(tester);
      expect(data(c)['Offset'], 30.0); // AltitudeCondition default
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('Data_offset')),
          matching: find.byType(TextField),
        ),
        '-',
      );
      await tester.pump();
      // '-' doesn't parse → no write; the model keeps its prior value (not 0).
      expect(data(c)['Offset'], 30.0);
    });

    testWidgets('a Data missing Comparator falls back to the condition default',
        (tester) async {
      // AltitudeCondition → LessThan(1); AboveHorizonCondition → GreaterThan(3).
      for (final (type, label) in [
        (_altitude, 'Less than (<)'),
        ('OpenAstroAra.Sequencer.Conditions.AboveHorizonCondition, OpenAstroAra.Sequencer',
            'Greater than (>)'),
      ]) {
        final data = conditionForType(type)!.build()['Data'] as Map<String, dynamic>;
        data.remove('Comparator'); // a body that arrived without the key
        final detail = SequenceDetail(
          id: 's',
          body: {
            r'$type':
                'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
            'Name': 'root',
            'Items': {r'$type': itemsWrapperType, r'$values': <Map<String, dynamic>>[]},
            'Conditions': {
              r'$type': conditionsWrapperType,
              r'$values': [
                {...conditionForType(type)!.build(), 'Data': data},
              ],
            },
          },
        );
        await _pump(tester, detail: detail, select: const []);
        expect(find.text(label), findsOneWidget, reason: type);
      }
    });

    testWidgets('a stored comparator outside the allow-list coerces (no assert)',
        (tester) async {
      // A body persisted with GreaterThanOrEqual (4) — not user-selectable.
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {r'$type': itemsWrapperType, r'$values': <Map<String, dynamic>>[]},
          'Conditions': {
            r'$type': conditionsWrapperType,
            r'$values': [
              {
                ...conditionForType(_altitude)!.build(),
                'Data': {
                  ...conditionForType(_altitude)!.build()['Data'] as Map<String, dynamic>,
                  'Comparator': 4,
                },
              },
            ],
          },
        },
      );
      final c = await _pump(tester, detail: detail, select: const []);
      expect(tester.takeException(), isNull); // no DropdownButton assert
      // The dropdown coerces to THIS condition's default (AltitudeCondition →
      // Less than), not a fixed GreaterThan bias, and never a blank.
      expect(find.text('Less than (<)'), findsOneWidget);
      // Editing an UNRELATED field preserves the raw stored comparator (4) —
      // coercion is display-only and never silently flips the loop direction.
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('Data_offset')),
          matching: find.byType(TextField),
        ),
        '15',
      );
      await tester.pump();
      expect(
        (conditionsOf(_nodeAt(c, const [])).single['Data'] as Map)['Comparator'],
        4,
      );
    });

    testWidgets('editing the target coordinates writes Data.Coordinates', (tester) async {
      final c = await pumpAltitude(tester);
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('Data_coords_ra_h')),
          matching: find.byType(TextField),
        ),
        '12',
      );
      await tester.pump();
      expect((data(c)['Coordinates'] as Map)['RAHours'], 12);
      // The other Data fields survive a coordinates edit.
      expect(data(c)['Comparator'], 1);
      expect(data(c)['Offset'], 30.0);
    });
  });

  group('container triggers editor', () {
    for (final (name, type, field, text, value) in [
      ('temperature', autofocusAfterTempChangeType, 'Amount', '1,500', 1.5),
      ('HFR', autofocusAfterHfrIncreaseType, 'Amount', '7,125', 7.125),
      ('drift', centerAfterDriftType, 'DistanceArcMinutes', '2,250', 2.25),
      ('exposure guard', unguidedExposureGuardType, 'MaxExposure', '1,200', 1200.0),
    ]) {
      testWidgets('trigger $name: a comma has thousands only in seconds', (
        tester,
      ) async {
        final c = await _pump(tester, detail: sampleDetail(), select: const []);
        final trigger = triggerForType(type)!;
        c.read(sequenceEditorProvider.notifier).addTriggerTo(const [], trigger);
        await tester.pump();
        final label = trigger.fields.firstWhere((f) => f.key == field).label;
        await tester.enterText(
          find.descendant(
            of: find
                .ancestor(of: find.text(label), matching: find.byType(Column))
                .first,
            matching: find.byType(TextField),
          ),
          text,
        );
        await tester.pump();
        expect(triggersOf(_nodeAt(c, const [])).single[field], value);
      });
    }

    testWidgets('shows the Triggers header and empty state for a bare container',
        (tester) async {
      await _pump(tester, detail: sampleDetail(), select: const []);
      expect(find.text('Triggers'), findsOneWidget);
      expect(find.text('No triggers.'), findsOneWidget);
    });

    testWidgets('adding Meridian Flip via the menu appends it to the body',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      await tester.tap(find.byTooltip('Add trigger'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Meridian Flip').last);
      await tester.pumpAndSettle();
      final triggers = triggersOf(_nodeAt(c, const []));
      expect(triggers, hasLength(1));
      expect(triggers.single[r'$type'], contains('MeridianFlipTrigger'));
      expect(triggers.single['TriggerRunner'], isA<Map>()); // empty runner built
      expect(find.text('No triggers.'), findsNothing);
    });

    testWidgets('removing a trigger deletes it from the body', (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addTriggerTo(
          const [],
          triggerForType(
              'OpenAstroAra.Sequencer.Trigger.MeridianFlip.MeridianFlipTrigger, OpenAstroAra.Sequencer')!);
      await tester.pump();
      expect(triggersOf(_nodeAt(c, const [])), hasLength(1));
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      expect(triggersOf(_nodeAt(c, const [])), isEmpty);
    });

    testWidgets('a Reconnect Device trigger edits its device via the dropdown',
        (tester) async {
      final c = await _pump(tester, detail: sampleDetail(), select: const []);
      c.read(sequenceEditorProvider.notifier).addTriggerTo(
          const [],
          triggerForType(
              'OpenAstroAra.Sequencer.Trigger.Connect.ReconnectTrigger, OpenAstroAra.Sequencer')!);
      await tester.pump();
      expect(triggersOf(_nodeAt(c, const [])).single['SelectedDevice'], 'Camera');
      // The trigger card renders the SelectedDevice stringEnum as a dropdown.
      await tester.tap(find.text('Camera'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mount').last);
      await tester.pumpAndSettle();
      expect(triggersOf(_nodeAt(c, const [])).single['SelectedDevice'], 'Mount');
    });
  });

  group('filter picker (SwitchFilter)', () {
    // Default filter-wheel labels: L R G B Hα OIII SII (+ one empty slot).
    testWidgets('shows the hint when unset and lists the configured filters',
        (tester) async {
      await _pump(tester, detail: _detailWith(_switchFilter), select: const [0]);
      expect(find.text('Select a filter'), findsOneWidget); // null Filter → hint
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Hα').last, findsOneWidget); // a configured slot label
      expect(find.text('OIII').last, findsOneWidget);
    });

    testWidgets('picking a filter writes a minimal FilterInfo (name + position)',
        (tester) async {
      final c = await _pump(tester, detail: _detailWith(_switchFilter), select: const [0]);
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OIII').last);
      await tester.pumpAndSettle();
      final filter = _nodeAt(c, [0])['Filter'] as Map;
      expect(filter['_name'], 'OIII');
      expect(filter['_position'], 5); // 0-based slot index (6th slot)
      expect(filter[r'$type'], contains('FilterInfo'));
    });

    testWidgets("a connected wheel's Alpaca names replace the slot labels",
        (tester) async {
      final c = await _pump(tester,
          detail: _detailWith(_switchFilter),
          select: const [0],
          connectedWheel: true);
      await tester.pumpAndSettle(); // the wheel status future resolves
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      expect(find.text('Hα'), findsNothing); // the profile label is not offered
      await tester.tap(find.text('Ha').last);
      await tester.pumpAndSettle();
      final filter = _nodeAt(c, [0])['Filter'] as Map;
      expect(filter['_name'], 'Ha');
      expect(filter['_position'], 4);
    });

    testWidgets('an unknown stored filter stays visible rather than blanking',
        (tester) async {
      final detail = SequenceDetail(
        id: 's',
        body: {
          r'$type':
              'OpenAstroAra.Sequencer.Container.SequentialContainer, OpenAstroAra.Sequencer',
          'Name': 'root',
          'Items': {
            r'$type': itemsWrapperType,
            r'$values': [
              {
                ..._node(_switchFilter),
                'Filter': {
                  r'$type': 'OpenAstroAra.Core.Model.Equipment.FilterInfo, OpenAstroAra.Core',
                  '_name': 'Clear',
                  '_position': 0,
                },
              },
            ],
          },
        },
      );
      await _pump(tester, detail: detail, select: const [0]);
      // 'Clear' isn't a configured slot but is shown as the selected value.
      expect(find.text('Clear'), findsOneWidget);
      expect(find.text('Select a filter'), findsNothing);
    });

    testWidgets('prompts to configure filters when no slots are labelled', (
      tester,
    ) async {
      final c = await _pump(
        tester,
        detail: _detailWith(_switchFilter),
        select: const [0],
      );
      final n = c.read(filterWheelLabelsProvider.notifier);
      for (
        var s = 1;
        s <= c.read(filterWheelLabelsProvider).value!.slotCount;
        s++
      ) {
        n.setLabel(s, '');
      }
      await tester.pump();
      expect(find.textContaining('No filters configured'), findsOneWidget);
    });
  });

  // #1157 — SetSwitchValue picks its hub and port by name from the daemon's
  // switch list instead of raw numbers. The stored fields stay the same ints
  // (AlpacaDeviceNumber, SwitchIndex = index among WRITABLE ports), so saved and
  // NINA-imported sequences load unchanged.
  group('switch picker (SetSwitchValue)', () {
    const deviceField = ValueKey('0/AlpacaDeviceNumber');
    const portField = ValueKey('0/SwitchIndex');

    testWidgets(
      'lists the known switches by name and writes the picked number',
      (tester) async {
        // Falsified by: AlpacaDeviceNumber rendered as a bare integer field, so
        // no switch name is offered and the user must know the device number.
        final c = await _pump(
          tester,
          detail: _detailWith(_setSwitch),
          select: const [0],
          switches: _hubs,
        );
        await tester.pumpAndSettle(); // the switch list resolves
        await tester.tap(find.byKey(deviceField));
        await tester.pumpAndSettle();
        expect(find.text('PowerBox (#0)'), findsWidgets);
        await tester.tap(find.text('RelayBox (#3)').last);
        await tester.pumpAndSettle();
        expect(_nodeAt(c, [0])['AlpacaDeviceNumber'], 3);
      },
    );

    testWidgets(
      "lists only the picked switch's writable ports and writes the writable index",
      (tester) async {
        // Falsified by: SwitchIndex rendered as a bare integer field, or a picker
        // that writes the ASCOM port id (2) instead of the writable index (1).
        final c = await _pump(
          tester,
          detail: _setSwitchWith(device: 0, index: 0),
          select: const [0],
          switches: _hubs,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(portField));
        await tester.pumpAndSettle();
        expect(find.text('Input V'), findsNothing); // read-only: not offered
        expect(find.text('Dew B'), findsWidgets);
        await tester.tap(find.text('Dew B').last);
        await tester.pumpAndSettle();
        expect(_nodeAt(c, [0])['SwitchIndex'], 1);
        expect(_nodeAt(c, [0])['AlpacaDeviceNumber'], 0);
      },
    );

    testWidgets(
      'the default -1 reads as the first switch and offers its ports',
      (tester) async {
        // Falsified by: the default rendered as the number -1. "First" is the
        // lowest-numbered switch, the daemon's own -1 rule.
        await _pump(
          tester,
          detail: _detailWith(_setSwitch),
          select: const [0],
          switches: _hubs,
        );
        await tester.pumpAndSettle();
        expect(find.text('First switch'), findsOneWidget);
        await tester.tap(find.byKey(portField));
        await tester.pumpAndSettle();
        expect(find.text('Dew A'), findsWidgets);
      },
    );

    testWidgets('a stored switch that is not known stays shown and unchanged', (
      tester,
    ) async {
      // Falsified by: a picker that blanks or rewrites a stored device number
      // it cannot find (a sequence built on another rig, or a hub that is off).
      final c = await _pump(
        tester,
        detail: _setSwitchWith(device: 7, index: 4),
        select: const [0],
        switches: _hubs,
      );
      await tester.pumpAndSettle();
      expect(find.text('Switch #7 (not connected)'), findsOneWidget);
      expect(_nodeAt(c, [0])['AlpacaDeviceNumber'], 7);
      expect(_nodeAt(c, [0])['SwitchIndex'], 4);
    });

    testWidgets(
      'a stored port past the writable list stays shown and unchanged',
      (tester) async {
        // Falsified by: a port picker that drops a stored index it has no port for.
        final c = await _pump(
          tester,
          detail: _setSwitchWith(device: 3, index: 5),
          select: const [0],
          switches: _hubs,
        );
        await tester.pumpAndSettle();
        expect(find.text('Writable port #5 (not available)'), findsOneWidget);
        expect(_nodeAt(c, [0])['SwitchIndex'], 5);
      },
    );

    SwitchDevice hub(List<SwitchPort> ports) => SwitchDevice(
      deviceId: 'pb',
      alpacaDeviceNumber: 0,
      name: 'PowerBox',
      connectionState: SwitchConnectionState.connected,
      ports: ports,
    );

    testWidgets(
      'a port after one that is missing from the list keeps the place that the daemon gives',
      (tester) async {
        // Falsified by: the place counted in the list, which leaves out port 1
        // while it cannot be read; the step would then set port 1 and not Cooler.
        final c = await _pump(
          tester,
          detail: _setSwitchWith(device: 0, index: 1),
          select: const [0],
          switches: [
            hub([_port(0, 'Dew A', place: 0), _port(2, 'Cooler', place: 2)]),
          ],
        );
        await tester.pumpAndSettle();
        expect(find.text('Writable port #1 (not available)'), findsOneWidget);
        await tester.tap(find.byKey(portField));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cooler').last);
        await tester.pumpAndSettle();
        expect(_nodeAt(c, [0])['SwitchIndex'], 2);
      },
    );

    testWidgets('a port whose place the daemon is not sure of is not offered', (
      tester,
    ) async {
      // Falsified by: a count that takes over for a port without a place.
      await _pump(
        tester,
        detail: _setSwitchWith(device: 0, index: 0),
        select: const [0],
        switches: [
          hub([_port(0, 'Dew A', place: 0), _port(2, 'Cooler')]),
        ],
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(portField));
      await tester.pumpAndSettle();
      expect(find.text('Dew A'), findsWidgets);
      expect(find.text('Cooler'), findsNothing);
    });

    testWidgets(
      'a list with a missing port and no places keeps the integer port field',
      (tester) async {
        // An older daemon, or no place that is sure.
        // Falsified by: a count over a list with a gap.
        await _pump(
          tester,
          detail: _setSwitchWith(device: 0, index: 0),
          select: const [0],
          switches: [
            hub([_port(0, 'Dew A'), _port(2, 'Cooler')]),
          ],
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(portField),
            matching: find.byType(TextField),
          ),
          findsOneWidget,
        );
      },
    );

    // The daemon resolves a number against all the switches it KNOWS
    // (SwitchService FindSwitchLocked): for -1, for an explicit n and for the
    // ambiguity check. It writes only to a connected one, so a step never goes to
    // another switch when its own drops off. The picker uses the same rule.
    final offHub = SwitchDevice(
      deviceId: 'pb',
      alpacaDeviceNumber: 0,
      name: 'PowerBox',
      connectionState: SwitchConnectionState.disconnected,
      ports: const [], // the daemon projects no ports for a switch that is not connected
    );

    testWidgets('the first switch is not another one while it is not connected', (
      tester,
    ) async {
      // Falsified by: a "first switch" that is the lowest number among CONNECTED
      // switches; the picker would offer RelayBox's ports for a step that the
      // daemon sends to PowerBox.
      await _pump(
        tester,
        detail: _detailWith(_setSwitch),
        select: const [0],
        switches: [offHub, _hubs[1]],
      );
      await tester.pumpAndSettle();
      expect(find.text('First switch'), findsOneWidget);
      expect(find.text('Port 0'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(portField),
          matching: find.byType(TextField),
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'a known switch that is not connected keeps the integer port field',
      (tester) async {
        // Falsified by: no picker (no name shown), or a port dropdown that is
        // empty for a switch whose ports the daemon does not list.
        final c = await _pump(
          tester,
          detail: _setSwitchWith(device: 0, index: 2),
          select: const [0],
          switches: [offHub, _hubs[1]],
        );
        await tester.pumpAndSettle();
        expect(find.text('PowerBox (#0, not connected)'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(portField),
            matching: find.byType(TextField),
          ),
          '3',
        );
        await tester.pump();
        expect(_nodeAt(c, [0])['SwitchIndex'], 3);
      },
    );

    testWidgets(
      'a number that two switches share is ambiguous, also when one is not connected',
      (tester) async {
        // Falsified by: no picker, or an ambiguity check over CONNECTED switches
        // only (the daemon refuses #3 too: the step may mean OldRelay).
        await _pump(
          tester,
          detail: _detailWith(_setSwitch),
          select: const [0],
          switches: [
            ..._hubs,
            SwitchDevice(
              deviceId: 'aux',
              alpacaDeviceNumber: 0,
              name: 'AuxBox',
              connectionState: SwitchConnectionState.connected,
              ports: [_port(0, 'Heater')],
            ),
            SwitchDevice(
              deviceId: 'old',
              alpacaDeviceNumber: 3,
              name: 'OldRelay',
              connectionState: SwitchConnectionState.disconnected,
              ports: const [],
            ),
          ],
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(deviceField));
        await tester.pumpAndSettle();
        expect(find.text('AuxBox / PowerBox (#0, ambiguous)'), findsWidgets);
        expect(find.text('OldRelay / RelayBox (#3, ambiguous)'), findsWidgets);
      },
    );

    testWidgets('with no switch known the number fields stay editable', (
      tester,
    ) async {
      // PIN (passes before the picker): offline editing (no daemon, or no hub
      // connected) keeps the raw integer fields.
      // Falsified by: a picker that replaces the fields with an empty dropdown.
      final c = await _pump(
        tester,
        detail: _detailWith(_setSwitch),
        select: const [0],
        switches: const [],
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byKey(deviceField),
          matching: find.byType(TextField),
        ),
        '2',
      );
      await tester.pump();
      expect(_nodeAt(c, [0])['AlpacaDeviceNumber'], 2);
    });

    testWidgets('a failed switch list keeps both number fields editable', (
      tester,
    ) async {
      // Falsified by: a picker that treats an errored list as "no switch" with an
      // empty dropdown instead of the integer fields.
      final c = await _pump(
        tester,
        detail: _detailWith(_setSwitch),
        select: const [0],
        switchListFails: true,
      );
      await tester.pumpAndSettle();
      for (final (key, text, field, want) in [
        (deviceField, '2', 'AlpacaDeviceNumber', 2),
        (portField, '3', 'SwitchIndex', 3),
      ]) {
        await tester.enterText(
          find.descendant(
            of: find.byKey(key),
            matching: find.byType(TextField),
          ),
          text,
        );
        await tester.pump();
        expect(_nodeAt(c, [0])[field], want);
      }
    });
  });
}

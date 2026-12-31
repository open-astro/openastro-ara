import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/help/registry.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/screens/settings/panels/safety_policies_panel.dart';
import 'package:openastroara/screens/settings/panels/session_calibration_panel.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/panel_save_registry.dart';
import 'package:openastroara/state/settings/safety_policies_state.dart';
import 'package:openastroara/widgets/help_icon.dart';
import 'package:openastroara/widgets/settings/editable_field.dart';

import '../../../support/fake_section_rig.dart';
import '../../../support/safety_section.dart';
import '../../../support/settings_values.dart';

// ADR 0015: Unattended running and Calibration edit the rig's copy of the
// safety section.

void main() {
  Future<FakeSafetySection> pumpOnRig(
    WidgetTester tester,
    Widget panel, {
    bool loaded = true,
    Locale? locale,
    SafetyPolicies rig = const TestSafetyPolicies(
      meridianPauseMin: 15,
      flatFramesPerFilter: 40,
    ),
  }) async {
    tester.view.physicalSize = const Size(1600, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final section = FakeSafetySection(
      initial: loaded ? rig : null,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeServerProvider.overrideWithValue(null),
          profileApiProvider.overrideWithValue(FakeSectionRig({}).api()),
          safetyPoliciesProvider.overrideWith(() => section),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: panel),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return section;
  }

  Future<void> save(WidgetTester tester, Type panel) async {
    final state = tester.state(find.byType(panel)) as PanelSaveRegistration;
    await state.panelSave();
    await tester.pump();
  }

  ProviderContainer containerOf(WidgetTester tester, Type panel) =>
      ProviderScope.containerOf(tester.element(find.byType(panel)));

  testWidgets(
    'Unattended running: Save with the section not loaded from the rig writes nothing and says so (ADR 0015)',
    (tester) async {
      final section = await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        loaded: false,
      );
      expect(find.textContaining('Not loaded'), findsOneWidget);
      expect(find.text('Auto flip'), findsNothing, reason: 'no default shows');
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts, isEmpty);
      expect(
        find.textContaining('Settings not loaded from the rig'),
        findsWidgets,
      );
    },
  );

  for (final (locale, header, label) in const [
    (Locale('en'), 'At the end of a plan', 'Park the mount at the end'),
    (Locale('pt', 'BR'), 'No fim de um plano', 'Estacionar a montagem no fim'),
  ]) {
    testWidgets('${locale.toLanguageTag()} the park switch has the words of the box in the Run window, and saves', (
      tester,
    ) async {
      final section = await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        locale: locale,
      );
      expect(find.text(header), findsOneWidget);
      final row = find.widgetWithText(SettingsSwitchRow, label);
      expect(tester.widget<SettingsSwitchRow>(row).value, isTrue);
      expect(find.descendant(of: row, matching: find.byType(HelpIcon)), findsOneWidget);
      await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
      await tester.pump();
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.parkIfNoMoreTargets, isFalse);
    });
  }

  testWidgets('Auto-resume says that the person opens a dome', (tester) async {
    await pumpOnRig(tester, const SafetyPoliciesPanel());
    expect(find.text('Pause + park + close dome'), findsOneWidget);
    expect(find.textContaining('Ara never opens it'), findsOneWidget);
  });

  testWidgets(
    'Unattended running: Save sends the edit made on the rig copy (ADR 0015)',
    (tester) async {
      final section = await pumpOnRig(tester, const SafetyPoliciesPanel());
      expect(find.text('15 min'), findsOneWidget, reason: 'the rig\'s pause');
      containerOf(tester, SafetyPoliciesPanel)
          .read(safetyPoliciesProvider.notifier)
          .setMeridianFlipAuto(false);
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.meridianFlipAuto, isFalse);
      expect(
        section.puts.single.meridianPauseMin,
        15,
        reason: 'the rest of the rig\'s copy goes back unchanged',
      );
      expect(find.text('Saved.'), findsOneWidget);
    },
  );

  testWidgets(
    'Calibration: Save with the section not loaded from the rig writes nothing and says so (ADR 0015)',
    (tester) async {
      final section = await pumpOnRig(
        tester,
        const SessionCalibrationPanel(),
        loaded: false,
      );
      expect(find.textContaining('Not loaded'), findsOneWidget);
      expect(
        find.text('Frames per filter'),
        findsNothing,
        reason: 'no default shows',
      );
      await save(tester, SessionCalibrationPanel);
      expect(section.puts, isEmpty);
      expect(
        find.textContaining('Settings not loaded from the rig'),
        findsWidgets,
      );
    },
  );

  testWidgets(
    'Calibration: the setting says that sky flats move the telescope, and where it will point',
    (tester) async {
      await pumpOnRig(tester, const SessionCalibrationPanel());
      expect(
        find.textContaining(
          'When the run ends after sunrise, it is too late for sky flats and Ara does not take them. Otherwise they start by themselves at the next dawn. '
          'The telescope moves then: it points 75° up, toward the east.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Calibration: the wait for the sun goes no higher than one degree under the horizon',
    (tester) async {
      await pumpOnRig(tester, const SessionCalibrationPanel());
      final row = find.widgetWithText(
        EditableNumberRow,
        'Wait for sun altitude (deg)',
      );
      final field = find.descendant(of: row, matching: find.byType(TextField));

      for (final (typed, kept) in [('0', -9.0), ('5', -9.0), ('-1', -1.0)]) {
        await tester.enterText(field, typed);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(
          containerOf(
            tester,
            SessionCalibrationPanel,
          ).read(safetyPoliciesProvider).value!.skyFlatSunAltitude,
          kept,
          reason: 'typed $typed',
        );
      }
    },
  );

  testWidgets(
    'Calibration: Save sends the edit made on the rig copy (ADR 0015)',
    (tester) async {
      final section = await pumpOnRig(tester, const SessionCalibrationPanel());
      expect(find.text('40'), findsOneWidget, reason: 'the rig\'s frames');
      containerOf(tester, SessionCalibrationPanel)
          .read(safetyPoliciesProvider.notifier)
          .setPostFlatParkMount(true);
      await save(tester, SessionCalibrationPanel);
      expect(section.puts.single.postFlatParkMount, isTrue);
      expect(
        section.puts.single.meridianPauseMin,
        15,
        reason: 'the rest of the rig\'s copy goes back unchanged',
      );
      expect(find.text('Saved.'), findsOneWidget);
    },
  );

  testWidgets(
    'Unattended running: the clearance altitude row shows only while the clearance limit is on, and both save to the rig (#1589)',
    (tester) async {
      final section = await pumpOnRig(tester, const SafetyPoliciesPanel());
      expect(find.byKey(const Key('safety-clearance-limit')), findsOneWidget);
      expect(
        find.byKey(const Key('safety-clearance-max-altitude')),
        findsNothing,
        reason: 'off on the rig: no altitude to set',
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const Key('safety-clearance-limit')),
          matching: find.byType(Switch),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('safety-clearance-max-altitude')), findsOneWidget);
      expect(find.text('80.0'), findsOneWidget, reason: "the rig's altitude");
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.clearanceLimitEnabled, isTrue);
      expect(section.puts.single.clearanceMaxAltitudeDeg, 80.0);
    },
  );

  Finder pausePicker() => find.descendant(
    of: find.byKey(const Key('safety-meridian-pause')),
    matching: find.byType(DropdownButton<int>),
  );

  testWidgets(
    'Unattended running: Stop before meridian offers exactly 5, 10, 15, 20 and 30 min, and picking 15 saves it to the rig (#1589)',
    (tester) async {
      final section = await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        rig: const TestSafetyPolicies(meridianPauseMin: 5),
      );
      expect(
        tester.widget<DropdownButton<int>>(pausePicker()).items!.map((i) => i.value),
        [5, 10, 15, 20, 30],
      );
      await tester.tap(pausePicker());
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 min').last);
      await tester.pumpAndSettle();
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.meridianPauseMin, 15);
    },
  );

  testWidgets(
    "Unattended running: an older rig's Stop before meridian off the list still shows (#1589)",
    (tester) async {
      await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        rig: const TestSafetyPolicies(meridianPauseMin: 12),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('12 min'), findsOneWidget);
    },
  );

  Finder sideOfPierSwitch() => find.descendant(
    of: find.byKey(const Key('safety-use-side-of-pier')),
    matching: find.byType(Switch),
  );

  testWidgets(
    "Unattended running: the side of pier switch sits with the meridian flip rows and shows the rig's value (#1589)",
    (tester) async {
      await pumpOnRig(tester, const SafetyPoliciesPanel());
      final row = find.byKey(const Key('safety-use-side-of-pier'));
      expect(row, findsOneWidget);
      expect(
        find.descendant(
          of: row,
          matching: find.text('Use telescope side of pier'),
        ),
        findsOneWidget,
      );
      const helpKey = 'safety.policies.meridian_use_side_of_pier';
      expect(
        find.descendant(
          of: row,
          matching: find.byWidgetPredicate(
            (w) => w is HelpIcon && w.helpKey == helpKey,
          ),
        ),
        findsOneWidget,
      );
      expect(helpRegistry.containsKey(helpKey), isTrue);
      final y = tester.getTopLeft(row).dy;
      expect(y, greaterThan(tester.getTopLeft(find.text('Auto flip')).dy));
      expect(
        y,
        lessThan(tester.getTopLeft(find.text('Re-center after flip')).dy),
      );
      expect(
        tester.widget<Switch>(sideOfPierSwitch()).value,
        isTrue,
        reason: 'on on the rig',
      );

      // A rig whose profile has it off shows it off.
      await tester.pumpWidget(const SizedBox());
      await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        rig: const TestSafetyPolicies(meridianUseSideOfPier: false),
      );
      expect(tester.widget<Switch>(sideOfPierSwitch()).value, isFalse);
    },
  );

  testWidgets(
    'Unattended running: turning the side of pier switch off saves it to the rig (#1589)',
    (tester) async {
      final section = await pumpOnRig(tester, const SafetyPoliciesPanel());
      await tester.tap(sideOfPierSwitch());
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(sideOfPierSwitch()).value, isFalse);
      expect(section.puts, isEmpty, reason: 'nothing is written before Save');
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.meridianUseSideOfPier, isFalse);
      expect(
        section.puts.single.meridianPauseMin,
        15,
        reason: "the rest of the rig's copy goes back unchanged",
      );
    },
  );

  testWidgets(
    'Unattended running: turning the side of pier switch back on saves it to the rig (#1589)',
    (tester) async {
      final section = await pumpOnRig(
        tester,
        const SafetyPoliciesPanel(),
        rig: const TestSafetyPolicies(meridianUseSideOfPier: false),
      );
      expect(tester.widget<Switch>(sideOfPierSwitch()).value, isFalse);
      await tester.tap(sideOfPierSwitch());
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(sideOfPierSwitch()).value, isTrue);
      await save(tester, SafetyPoliciesPanel);
      expect(section.puts.single.meridianUseSideOfPier, isTrue);
    },
  );
}

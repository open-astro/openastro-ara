import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/screens/settings/panels/diagnostics_mode_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_dome_panel.dart';
import 'package:openastroara/screens/settings/panels/equipment_guider_panel.dart';
import 'package:openastroara/screens/settings/panels/imaging_autofocus_panel.dart';
import 'package:openastroara/screens/settings/panels/safety_policies_panel.dart';
import 'package:openastroara/screens/settings/panels/session_filenames_panel.dart';
import 'package:openastroara/screens/settings/panels/session_notifications_panel.dart';
import 'package:openastroara/state/profile_management_state.dart';
import 'package:openastroara/state/saved_server_state.dart';
import 'package:openastroara/state/settings/panel_save_registry.dart';

import '../../../support/fake_section_rig.dart';

// #2466: a setting that the rig only stores stays in its place, cannot be
// changed and says so. What the profile holds is kept.

const _en = Locale('en');
const _pt = Locale('pt', 'BR');

final _says = {
  _en: 'Ara does not act on this yet.',
  _pt: 'O Ara ainda não faz nada com isto.',
};

/// A setting that nothing on the rig reads: its page, its label, where the
/// profile keeps it, a value that is not the default, and what to use instead.
typedef _Stored = ({
  Widget panel,
  String label,
  String section,
  String field,
  Object value,
  String instead,
});

const _stored = <_Stored>[
  (
    panel: SafetyPoliciesPanel(),
    label: 'Skip target if recovery fails',
    section: 'safety',
    field: 'skip_target_if_recovery_fails',
    value: false,
    instead: 'On guider lost',
  ),
  (
    panel: SessionNotificationsPanel(),
    label: 'Sequence complete',
    section: 'notifications',
    field: 'on_sequence_complete',
    value: false,
    instead: 'sends no message',
  ),
  (
    panel: SessionNotificationsPanel(),
    label: 'Autofocus failed',
    section: 'notifications',
    field: 'on_autofocus_failed',
    value: false,
    instead: 'sends no message',
  ),
  (
    panel: SessionNotificationsPanel(),
    label: 'Plate solve failed (×N)',
    section: 'notifications',
    field: 'on_plate_solve_failed',
    value: false,
    instead: 'sends no message',
  ),
  (
    panel: ImagingAutofocusPanel(),
    label: 'Method',
    section: 'autofocus',
    field: 'method',
    value: 'fwhm',
    instead: 'picks the curve itself',
  ),
  (
    panel: ImagingAutofocusPanel(),
    label: 'After filter change',
    section: 'autofocus',
    field: 'run_after_filter_change',
    value: false,
    instead: 'three triggers below',
  ),
  (
    panel: ImagingAutofocusPanel(),
    label: 'Abort sequence if AF fails',
    section: 'autofocus',
    field: 'abort_sequence_on_af_failure',
    value: false,
    instead: 'pauses the plan',
  ),
  (
    panel: SessionFilenamesPanel(),
    label: 'Date separator',
    section: 'filenames',
    field: 'date_separator',
    value: 'dash',
    instead: 'file name template',
  ),
];

/// A switch of the same section that works, on in [rigDefaults]: its label and field.
const _works = {
  'safety': ('Auto-resume when safe', 'auto_resume_when_safe'),
  'notifications': ('Safety event', 'on_safety_event'),
  'autofocus': ('Restore position on failure', 'restore_position_on_failure'),
  'filenames': ('Optics', 'header_optics'),
};

FakeSectionRig _rig([Map<String, Map<String, Object?>> changes = const {}]) =>
    FakeSectionRig({
      for (final MapEntry(:key, :value) in rigDefaults.entries)
        key: {...value, ...?changes[key]},
      'storage': rigStorage,
    });

Future<ProviderContainer> _pump(
  WidgetTester tester,
  FakeSectionRig rig,
  Widget panel, {
  Size size = const Size(1400, 5000),
  Locale locale = _en,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [
      profileApiProvider.overrideWithValue(rig.api()),
      activeServerProvider.overrideWithValue(null),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: panel),
      ),
    ),
  );
  await tester.pumpAndSettle();
  // The template and the date separator are behind this fold.
  final advanced = find.widgetWithText(ExpansionTile, 'Advanced');
  if (advanced.evaluate().isNotEmpty) {
    await tester.tap(advanced);
    await tester.pumpAndSettle();
  }
  return container;
}

/// The control of a settings row, by the name it has for a screen reader.
Finder _control(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

/// The names of the controls where Tab stops, until it is back at the first.
Future<Set<String>> _tabStops(WidgetTester tester) async {
  final seen = <FocusNode>{};
  final names = <String>{};
  while (true) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final node = primaryFocus!;
    if (!seen.add(node)) return names;
    node.context!.visitAncestorElements((e) {
      final label = switch (e.widget) {
        Semantics(:final properties) => properties.label,
        _ => null,
      };
      if (label != null) names.add(label);
      return true;
    });
  }
}

Future<void> _save(WidgetTester tester, ProviderContainer container) async {
  await tester.runAsync(container.read(panelSaveActionProvider)!);
  await tester.pumpAndSettle();
}

void main() {
  for (final s in _stored) {
    testWidgets('"${s.label}" cannot be changed and says why, by touch, '
        'keyboard and screen reader (#2466)', (tester) async {
      final semantics = tester.ensureSemantics();
      final rig = _rig();
      final container = await _pump(tester, rig, s.panel);
      final node = tester.getSemantics(_control(s.label));
      expect(node, isSemantics(isEnabled: false, hasEnabledState: true));
      expect(node.hint, startsWith(_says[_en]!));
      expect(node.hint, contains(s.instead));
      expect(find.text(node.hint), findsWidgets, reason: 'the line is shown');

      final stops = await _tabStops(tester);
      expect(stops, contains(_works[s.section]!.$1), reason: 'Tab goes round');
      expect(stops, isNot(contains(s.label)), reason: 'Tab passes it by');
      await tester.tap(_control(s.label), warnIfMissed: false);
      await tester.pumpAndSettle();
      await _save(tester, container);
      final saved = rig.puts.singleWhere((p) => p.section == s.section);
      expect((saved.body! as Map)[s.field], rigDefaults[s.section]![s.field]);
      semantics.dispose();
    });

    testWidgets('a profile keeps its "${s.label}" when another setting of the '
        'page is saved (#2466)', (tester) async {
      final rig = _rig({
        s.section: {s.field: s.value},
      });
      final container = await _pump(tester, rig, s.panel);
      final (label, field) = _works[s.section]!;
      await tester.tap(
        find.descendant(
          of: _control(label),
          matching: find.byType(Switch),
        ),
      );
      await tester.pump();
      await _save(tester, container);
      final saved = rig.puts.singleWhere((p) => p.section == s.section);
      expect((saved.body! as Map)[field], isFalse);
      expect((saved.body! as Map)[s.field], s.value);
    });
  }

  testWidgets('the alerts that Ara sends can still be switched (#2466)', (
    tester,
  ) async {
    await _pump(tester, _rig(), const SessionNotificationsPanel());
    for (final label in [
      'Sequence paused',
      'Critical diagnostic',
      'Safety event',
    ]) {
      final row = find.descendant(
        of: _control(label),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(row).onChanged, isNotNull, reason: label);
    }
  });

  for (final (locale, line) in const [
    (_en, 'A plan that waits for you'),
    (_pt, 'Um plano que espera por você'),
  ]) {
    testWidgets('"Sequence paused" says in $locale what it sends (#2466)', (
      tester,
    ) async {
      await _pump(
        tester,
        _rig(),
        const SessionNotificationsPanel(),
        size: const Size(390, 7000),
        locale: locale,
      );
      expect(tester.takeException(), isNull);
      final hint = find.textContaining(line);
      expect(hint, findsOneWidget);
      final text = tester.widget<Text>(hint).data!;
      expect(text, contains('"Safety event"'));
      expect(text, contains('"Put the rig to bed if nobody responds"'));
    });
  }

  testWidgets('"On guider lost" promises no time limit for a lost star (#2466)', (
    tester,
  ) async {
    await _pump(tester, _rig(), const SafetyPoliciesPanel());
    expect(find.text('Pause + retry'), findsOneWidget);
    expect(find.textContaining('until timeout'), findsNothing);
  });

  group('When something breaks (#2466)', () {
    const modes = {
      'pause_on_critical': 'Pause on critical',
      'abort_on_critical': 'Abort on critical',
    };

    for (final MapEntry(key: mode, value: label) in modes.entries) {
      testWidgets('"$label" cannot be chosen and says why', (tester) async {
        final rig = _rig();
        await _pump(tester, rig, const DiagnosticsModePanel());
        final row = tester.getSemantics(find.text(label));
        expect(row, isSemantics(isEnabled: false, isChecked: false));
        expect(row.label, contains(_says[_en]!));
        expect(row.label, contains('When to stop'));
        await tester.tap(find.text(label), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(rig.puts, isEmpty);
      });

      testWidgets('a profile with "$label" shows it and can go back to Notify '
          'only', (tester) async {
        final rig = _rig({
          'diagnostics-mode': {'mode': mode},
        });
        await _pump(tester, rig, const DiagnosticsModePanel());
        final row = tester.getSemantics(find.text(label));
        expect(row, isSemantics(isEnabled: false, isChecked: true));
        expect(row.label, contains(_says[_en]!));
        expect(rig.puts, isEmpty, reason: 'opening the page changes nothing');
        await tester.tap(find.text('Notify only (default)'));
        await tester.pumpAndSettle();
        expect(rig.puts.single.body, {'mode': 'notify_only'});
      });
    }
  });

  for (final locale in [_en, _pt]) {
    testWidgets('a phone in $locale shows each reason whole (#2466)', (
      tester,
    ) async {
      const rows = [
        (SafetyPoliciesPanel(), 1),
        (SessionNotificationsPanel(), 3),
        (ImagingAutofocusPanel(), 3),
        (SessionFilenamesPanel(), 1),
        (DiagnosticsModePanel(), 2),
      ];
      for (final (panel, count) in rows) {
        await _pump(
          tester,
          _rig(),
          panel,
          size: const Size(390, 7000),
          locale: locale,
        );
        expect(tester.takeException(), isNull, reason: '$panel');
        expect(
          find.textContaining(_says[locale]!),
          findsNWidgets(count),
          reason: '$panel',
        );
      }
    });
  }

  for (final (panel, line) in const [
    (EquipmentDomePanel(), 'Ara can then turn the dome'),
    (EquipmentGuiderPanel(), 'On by default'),
  ]) {
    testWidgets('$panel says that auto-connect is on by default (#2466)', (
      tester,
    ) async {
      await _pump(tester, _rig(), panel);
      expect(find.textContaining('Off by default'), findsNothing);
      expect(find.textContaining(line), findsOneWidget);
    });
  }
}

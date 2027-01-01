import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/polar_align.dart';
import 'package:openastroara/screens/tabs/setup_tab.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/focus/guide_focus_state.dart';
import 'package:openastroara/state/polar_align/polar_align_state.dart';
import 'package:openastroara/models/preflight_checklist.dart';
import 'package:openastroara/state/preflight/preflight_state.dart';
import 'package:openastroara/state/rig_setup_state.dart';
import 'package:openastroara/state/settings/settings_nav.dart';
import 'package:openastroara/state/app_shell_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';
import 'package:openastroara/widgets/focus/focusing_pane.dart';
import 'package:openastroara/widgets/imaging/polar_align_panel.dart';

import '../../support/phd2_section.dart';
import '../../support/real_fonts.dart';
import '../../support/screen_words.dart';
import '../../support/settings_values.dart';

/// Overridable live-state stub — same shape the polar align panel tests use.
class _StubLiveNotifier extends PolarAlignLiveNotifier {
  final PolarAlignLive initial;
  _StubLiveNotifier(this.initial);
  @override
  PolarAlignLive build() => initial;
}

class _StubAutofocus extends AutofocusLiveNotifier {
  final AutofocusLive initial;
  _StubAutofocus(this.initial);
  @override
  AutofocusLive build() => initial;
  @override
  Future<void> refresh() async {}
}

class _StubGuideFocus extends GuideFocusNotifier {
  @override
  GuideFocusLive build() => GuideFocusLive.idle;
  @override
  Future<void> refresh() async {}
}

class _StubPrompt extends PreflightPromptNotifier {
  @override
  Future<PreflightPromptState> build() async =>
      const PreflightPromptState(shouldPrompt: false, acknowledgedTonight: false);
}

class _StubChecklist extends PreflightChecklistNotifier {
  _StubChecklist(this._value);
  final PreflightChecklist? _value;
  @override
  Future<PreflightChecklist?> build() async => _value;
}

class _ConfiguredPhd2Notifier extends Phd2SettingsNotifier {
  @override
  LoadedSection<Phd2Settings> build() => LoadedSection(value: const TestPhd2Settings(
      guiderCamera: 'Alpaca Camera [rc91.lan:6800/0]',
      guideFocalLength: 240,
      guidePixelSize: 2.9),
      source: SectionSource.rig);
}

// Guide optics entered but no camera picked: the profile a fresh-install
// field night saved, whose guider never connected a camera.
class _OpticsOnlyPhd2Notifier extends Phd2SettingsNotifier {
  @override
  LoadedSection<Phd2Settings> build() => LoadedSection(
      value: const TestPhd2Settings(guideFocalLength: 200, guidePixelSize: 2.9),
      source: SectionSource.rig);
}

Widget _harness({
  bool opticsOnly = false,
  PolarAlignLive live = const PolarAlignLive(),
  bool guiderConfigured = false,
  AutofocusLive autofocus = AutofocusLive.idle,
  PreflightChecklist? checklist,
  List<Override> more = const [],
  Locale? locale,
}) {
  return ProviderScope(
    overrides: [
      ...more,
      preflightPromptProvider.overrideWith(_StubPrompt.new),
      preflightChecklistProvider.overrideWith(() => _StubChecklist(checklist)),
      polarAlignLiveProvider.overrideWith(() => _StubLiveNotifier(live)),
      autofocusLiveProvider.overrideWith(() => _StubAutofocus(autofocus)),
      guideFocusProvider.overrideWith(_StubGuideFocus.new),
      if (guiderConfigured)
        phd2SettingsProvider.overrideWith(_ConfiguredPhd2Notifier.new)
      else if (opticsOnly)
        phd2SettingsProvider.overrideWith(_OpticsOnlyPhd2Notifier.new)
      else
        // The rig's copy of a guider never set up (ADR 0015: the verdict
        // waits for the rig's copy).
        phd2FromRig(),
    ],
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SetupTab()),
    ),
  );
}

/// What the rig says now, for a test that fixes it meanwhile.
class _Facts extends Notifier<RigSetupFacts?> {
  @override
  RigSetupFacts? build() => const RigSetupFacts(
    latitudeDeg: 0,
    longitudeDeg: 0,
    opticsConfigured: false,
  );
  void set(RigSetupFacts? facts) => state = facts;
}

final _facts = NotifierProvider<_Facts, RigSetupFacts?>(_Facts.new);

/// The right-hand side of the Checklist at [step].
Future<void> _open(WidgetTester t, SetupStep step) async {
  ProviderScope.containerOf(t.element(find.byType(SetupTab))).read(setupStepProvider.notifier).select(step);
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('no line of the Checklist stays English in Brazilian Portuguese (#1751)', (t) async {
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1400, 1000);
    addTearDown(t.view.reset);
    final left = <String, Set<String>>{};
    for (final configured in [false, true]) {
      final lines = <Locale, Map<SetupStep, Set<String>>>{};
      for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_harness(locale: locale, guiderConfigured: configured));
        for (final step in SetupStep.values) {
          await _open(t, step);
          (lines[locale] ??= {})[step] = linesIn(find.byType(SetupTab));
        }
      }
      for (final step in SetupStep.values) {
        final still = leftEnglish(lines[const Locale('en')]![step]!, lines[const Locale('pt', 'BR')]![step]!,
            shared: {'Smart Focus'});
        if (still.isNotEmpty) left['$step, configured: $configured'] = still;
      }
    }
    expect(left, isEmpty);
  });

  group('the Checklist fits a narrow window', () {
    setUpAll(loadRealFonts);
    for (final locale in const [Locale('en'), Locale('pt', 'BR')]) {
      for (final text in [1.0, 2.0]) {
        testWidgets('$locale, text x$text (#1751)', (t) async {
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(360, 800);
          t.platformDispatcher.textScaleFactorTestValue = text;
          addTearDown(t.view.reset);
          addTearDown(t.platformDispatcher.clearAllTestValues);
          await t.pumpWidget(_harness(locale: locale));
          await _open(t, SetupStep.connect);
          // A row that does not fit fails the test by itself.
          final l10n = lookupAppLocalizations(locale);
          final button = find.widgetWithText(TextButton, l10n.checklistConfigure).first;
          await t.ensureVisible(button);
          await t.pump();
          expect(button.hitTestable(), findsOneWidget);
          expect(find.text(l10n.checklistConnect).hitTestable(), findsWidgets, reason: 'the list keeps its place');
          for (final width in [360.0, 600.0, 700.0]) {
            t.view.physicalSize = Size(width, 800);
            await _open(t, SetupStep.polarAlign);
            expect(find.text(l10n.homeAskActionPolarAlign), findsWidgets);
            expect(t.takeException(), isNull, reason: 'Polar Align at $width');
          }
        });
      }
    }
  });

  testWidgets('Standard: the Checklist heads with what the rig still needs, until all is done', (t) async {
    await t.pumpWidget(_harness(more: [
      rigSetupFactsProvider.overrideWith((ref) => ref.watch(_facts)),
    ]));
    await t.pump();
    final list = find.byKey(const Key('rig-setup-checklist'));
    expect(list, findsOneWidget);
    expect(find.text('0 of 2 done'), findsOneWidget);
    expect(find.byKey(const Key('rig-setup-site-missing')), findsOneWidget);
    expect(find.byKey(const Key('rig-setup-optics-missing')), findsOneWidget);
    // Above the steps.
    expect(t.getTopLeft(list).dy, lessThan(t.getTopLeft(find.text('Polar align')).dy));

    await t.tap(find.byKey(const Key('rig-setup-optics-action')));
    await t.pump();
    final container = ProviderScope.containerOf(t.element(list));
    expect(container.read(selectedSettingsPanelProvider), 'img.optics');
    expect(container.read(selectedTabIndexProvider), kOptionsTabIndex);

    container.read(_facts.notifier).set(const RigSetupFacts(
      latitudeDeg: 51.5,
      longitudeDeg: -0.1,
      opticsConfigured: true,
    ));
    await t.pump();
    expect(list, findsNothing);
  });

  testWidgets('shows the checklist with all four steps, no "Tonight" header', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    expect(find.text('Tonight'), findsNothing);
    expect(find.text('Connect equipment'), findsWidgets); // row + pane title
    expect(find.text('Smart Focus'), findsOneWidget);
    expect(find.text('Main scope and guide camera'), findsOneWidget);
    expect(find.text('Polar align'), findsOneWidget);
    expect(find.text('Calibration frames'), findsOneWidget);
    // Default pane is the connect step.
    expect(find.text('Mount'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
  });

  testWidgets('the Checklist rows are in Brazilian Portuguese (#1751)', (t) async {
    PreflightChecklist check(String state) => PreflightChecklist(
      items: [PreflightItem(key: 'x', status: state, title: 'x', detail: '')],
      generatedUtc: DateTime.utc(2026),
      alarmDevice: 'phone',
      alarmSoundEnabled: true,
      allGood: state == 'ok',
    );
    for (final (focus, polar, sleep) in [
      (AutofocusLive.idle, const PolarAlignLive(), null),
      (
        const AutofocusLive(
          focusedThisSession: true,
          run: AutofocusRun(state: AutofocusRunStates.complete, finalPosition: 9850, finalHfr: 1.42),
        ),
        const PolarAlignLive(phase: PolarAlignStates.stopped, zone: 'green', totalErrorArcmin: 0.8),
        check('ok'),
      ),
      (
        const AutofocusLive(run: AutofocusRun(state: AutofocusRunStates.failed)),
        const PolarAlignLive(phase: PolarAlignStates.failed),
        check('fail'),
      ),
    ]) {
      Future<Set<String>> rows(Locale locale) async {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_harness(autofocus: focus, live: polar, checklist: sleep, locale: locale));
        await t.pump();
        await t.pump();
        return {
          for (final e in find.descendant(of: find.byType(ListTile), matching: find.byType(Text)).evaluate())
            (e.widget as Text).data!,
        };
      }

      final english = await rows(const Locale('en'));
      final portuguese = await rows(const Locale('pt', 'BR'));
      expect(english, hasLength(12));
      expect(portuguese.intersection(english), {'Smart Focus'});
      if (sleep?.hasFailure == false) {
        expect(portuguese, containsAll(['Em foco — HFR 1,42 em 9850', 'Alinhado — a 0,8′ do polo']));
      }
    }
  });

  testWidgets('selecting Focusing shows the focusing pane', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    await t.tap(find.text('Smart Focus'));
    await t.pumpAndSettle();
    expect(find.byType(FocusingPane), findsOneWidget);
    expect(find.text('Main telescope'), findsOneWidget);
    expect(find.text('Guide camera'), findsOneWidget);
    expect(find.text('MAIN TELESCOPE'), findsOneWidget);
  });

  testWidgets('a focused session shows the in-focus subtitle', (t) async {
    await t.pumpWidget(_harness(
      autofocus: const AutofocusLive(
        focusedThisSession: true,
        run: AutofocusRun(state: AutofocusRunStates.complete, finalPosition: 9850, finalHfr: 1.42),
      ),
    ));
    await t.pump();
    expect(find.text('In focus — HFR 1.42 at 9850'), findsOneWidget);
  });

  testWidgets('selecting Polar align shows the bullseye panel', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    await t.tap(find.text('Polar align'));
    await t.pumpAndSettle();
    expect(find.byType(PolarAlignPanel), findsOneWidget);
  });

  testWidgets('aligned session shows the green-check subtitle', (t) async {
    await t.pumpWidget(_harness(
      live: const PolarAlignLive(
        phase: PolarAlignStates.stopped,
        zone: 'green',
        totalErrorArcmin: 0.8,
      ),
    ));
    await t.pump();
    expect(find.text('Aligned — 0.8′ from the pole'), findsOneWidget);
  });

  testWidgets('unaligned session shows the pending subtitle', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    expect(find.text('Not aligned this session'), findsOneWidget);
  });

  testWidgets('selecting Calibration frames shows the shortcut pane',
      (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    await t.tap(find.text('Calibration frames'));
    await t.pumpAndSettle();
    expect(find.text('Open Calibration'), findsOneWidget);
  });

  testWidgets('unconfigured guider gets the first-run wizard callout',
      (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    expect(find.text('Set up the guider…'), findsOneWidget);
    expect(find.text('Re-run guider wizard…'), findsNothing);
  });

  testWidgets('Guider: the set-up verdict waits for the rig\'s copy, never a default (ADR 0015)',
      (t) async {
    await t.pumpWidget(ProviderScope(
      overrides: [
        preflightPromptProvider.overrideWith(_StubPrompt.new),
        preflightChecklistProvider.overrideWith(() => _StubChecklist(null)),
        polarAlignLiveProvider.overrideWith(() => _StubLiveNotifier(const PolarAlignLive())),
        autofocusLiveProvider.overrideWith(() => _StubAutofocus(AutofocusLive.idle)),
        guideFocusProvider.overrideWith(_StubGuideFocus.new),
        // A rig that does not answer: the guider settings stay not loaded.
        phd2SettingsProvider.overrideWith(() => FakePhd2Section(initial: null)),
      ],
      child: const MaterialApp(home: Scaffold(body: SetupTab())),
    ));
    await t.pump();
    expect(find.text('Set up the guider…'), findsNothing);
    expect(find.text('Re-run guider wizard…'), findsOneWidget);
  });

  testWidgets('guide optics without a guide camera still get the callout',
      (t) async {
    await t.pumpWidget(_harness(opticsOnly: true));
    await t.pump();
    expect(find.text('Set up the guider…'), findsOneWidget);
  });

  testWidgets('configured guider demotes the wizard to a re-run link',
      (t) async {
    await t.pumpWidget(_harness(guiderConfigured: true));
    await t.pump();
    expect(find.text('Re-run guider wizard…'), findsOneWidget);
    expect(find.text('Set up the guider…'), findsNothing);
  });

  testWidgets('#1138 §58.14 Before you sleep is the fifth row and shows the checklist pane', (t) async {
    final checklist = PreflightChecklist(
      generatedUtc: DateTime.utc(2026, 7, 19, 5),
      items: const [PreflightItem(key: 'mount', status: 'fail', title: 'Mount safety', detail: 'Mount is parked.')],
      allGood: false,
    );
    await t.pumpWidget(_harness(checklist: checklist));
    await t.pumpAndSettle();
    expect(find.text('Before you sleep'), findsOneWidget);
    expect(find.text('Something needs attention — see the panel'), findsOneWidget);
    await t.tap(find.text('Before you sleep'));
    await t.pumpAndSettle();
    expect(find.textContaining('Mount is parked.'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('I know — let me go to bed'), findsOneWidget);
  });

  testWidgets('#1138 without a daemon checklist the pane says so', (t) async {
    await t.pumpWidget(_harness());
    await t.pumpAndSettle();
    expect(find.text('The pre-flight check, once before bed'), findsOneWidget);
    await t.tap(find.text('Before you sleep'));
    await t.pumpAndSettle();
    expect(find.textContaining('No checklist'), findsOneWidget);
  });
}

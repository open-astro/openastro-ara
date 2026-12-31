import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:openastroara/models/autofocus_run.dart';
import 'package:openastroara/models/bahtinov_focus.dart';
import 'package:openastroara/models/collimation_verdict.dart';
import 'package:openastroara/models/equipment_device_status.dart';
import 'package:openastroara/models/focuser_status.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/widgets/focus/collimation_dial.dart';
import 'package:openastroara/models/guide_focus.dart';
import 'package:openastroara/state/equipment/focuser_state.dart';
import 'package:openastroara/state/focus/autofocus_live_state.dart';
import 'package:openastroara/state/focus/bahtinov_focus_state.dart';
import 'package:openastroara/state/focus/guide_focus_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/settings/loaded_section.dart';
import 'package:openastroara/state/settings/phd2_settings_state.dart';
import 'package:openastroara/theme/ara_colors.dart';
import 'package:openastroara/widgets/fit_pane.dart';
import 'package:openastroara/widgets/focus/bahtinov_focus_card.dart';
import 'package:openastroara/widgets/focus/focusing_pane.dart';
import 'package:openastroara/widgets/focus/guide_focus_card.dart';
import 'package:openastroara/widgets/focus/focus_frame_view.dart';
import 'package:openastroara/widgets/focus/v_curve_chart.dart';
import 'package:openastroara/widgets/focus/focus_section.dart';
import 'package:openastroara/widgets/status_indicator.dart';
import 'package:openastroara/l10n/l10n.dart';
import 'package:openastroara/l10n_delegates.dart';
import '../../support/real_fonts.dart';
import '../../support/screen_words.dart';
import '../../support/settings_values.dart';

class _StubAutofocus extends AutofocusLiveNotifier {
  final AutofocusLive initial;
  _StubAutofocus(this.initial);
  @override
  AutofocusLive build() => initial;
  @override
  Future<void> refresh() async {}
}

class _StubGuideFocus extends GuideFocusNotifier {
  final GuideFocusLive initial;
  _StubGuideFocus(this.initial);
  @override
  GuideFocusLive build() => initial;
  @override
  Future<void> refresh() async {}
}

/// These tests cover the autofocus side; without a focuser the card would
/// otherwise open on the Bahtinov mask (see bahtinov_focus_card_test).
class _PinnedAutofocus extends MainFocusMethodNotifier {
  @override
  MainFocusMethod? build() => MainFocusMethod.autofocus;
}

/// A Bahtinov readout found running: another client started it, or a reconnect.
class _Reading extends BahtinovFocusNotifier {
  @override
  BahtinovFocusLive build() => const BahtinovFocusLive(
        status: BahtinovFocusStatus(
            active: true, state: BahtinovFocusStates.running, exposureSec: 2, seq: 0,
            recent: [], zonePx: 0.3, zoneFromOptics: false, hasFrame: false),
      );
  @override
  Future<void> refresh() async {}
}

class _RefusedBahtinov extends BahtinovFocusNotifier {
  @override
  BahtinovFocusLive build() => const BahtinovFocusLive(actionError: 'refused');
  @override
  Future<void> refresh() async {}
}

class _OagPhd2 extends Phd2SettingsNotifier {
  @override
  LoadedSection<Phd2Settings> build() => LoadedSection(value: const TestPhd2Settings(guiderSetupType: 'oag', guiderCamera: 'Alpaca Camera [rc91.lan:6800/1]'),
      source: SectionSource.rig);
}

class _Focuser extends FocuserNotifier {
  @override
  Future<FocuserStatus?> build() async => FocuserStatus(
        deviceId: 'f1', name: 'EAF', connectionState: EquipmentConnectionState.connected, capabilities: null,
        runtimeState: 'idle', position: 12000, temperature: 12.5, tempCompEnabled: false,
      );
}

class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => GuiderStatus(
        name: 'Guider', connectionState: GuiderConnectionState.connected, runtimeState: GuiderRuntimeState.stopped);
}

const _ptBr = Locale('pt', 'BR');

Widget _harness({
  Locale locale = const Locale('en'),
  AutofocusLive autofocus = AutofocusLive.idle,
  GuideFocusLive guide = GuideFocusLive.idle,
  bool oag = false,
  Size pane = const Size(1100, 3200),
  List<Override> extra = const [],
}) =>
    ProviderScope(
      overrides: [
        autofocusLiveProvider.overrideWith(() => _StubAutofocus(autofocus)),
        guideFocusProvider.overrideWith(() => _StubGuideFocus(guide)),
        mainFocusMethodProvider.overrideWith(_PinnedAutofocus.new),
        if (oag) phd2SettingsProvider.overrideWith(_OagPhd2.new),
        ...extra,
      ],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SizedBox.fromSize(size: pane, child: const FocusingPane())),
      ),
    );

const _completed = AutofocusRun(
  state: AutofocusRunStates.complete,
  mode: 'classic',
  trigger: 'manual',
  startPosition: 10000,
  finalPosition: 9850,
  finalHfr: 1.42,
  finalStars: 41,
  filter: 'L',
  focuserTemperatureC: 12.5,
  totalSteps: 9,
  completedSteps: 9,
  sweepAttempt: 1,
  durationSeconds: 95,
  probes: [
    AutofocusProbe(index: 1, phase: 'coarse', position: 10000, hfr: 6.1, stars: 0, kept: true),
    AutofocusProbe(index: 2, phase: 'fine', position: 10250, hfr: 3.1, stars: 38, kept: true),
    AutofocusProbe(index: 3, phase: 'fine', position: 10050, hfr: 2.0, stars: 40, kept: true),
    AutofocusProbe(index: 4, phase: 'fine', position: 9850, hfr: 1.45, stars: 41, kept: true),
    AutofocusProbe(index: 5, phase: 'fine', position: 9650, hfr: 2.1, stars: 39, kept: true),
    AutofocusProbe(index: 6, phase: 'fine', position: 9450, hfr: 0, stars: 1, kept: false),
  ],
  fit: AutofocusFit(
    algorithm: 'parabolic',
    rSquared: 0.98,
    bestPosition: 9851,
    predictedHfr: 1.44,
    withinSampledRange: true,
    curve: [AutofocusCurvePoint(9450, 3.0), AutofocusCurvePoint(9850, 1.44), AutofocusCurvePoint(10250, 3.0)],
  ),
);

/// The shell around the Setup pane: 64 top bar + 40 status bar, an 80 rail
/// and the 280 checklist (+ dividers).
Size _setupPane(Size window) => Size(window.width - 362, window.height - 104);

/// A window of [window] logical px, with the Setup pane it leaves.
Future<Size> _window(WidgetTester t, Size window) async {
  t.view.physicalSize = window;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  return _setupPane(window);
}

double _paneScroll(WidgetTester t) => t
    .state<ScrollableState>(find.descendant(of: find.byType(FitPane), matching: find.byType(Scrollable)).first)
    .position
    .maxScrollExtent;

const _guideLive = GuideFocusStatus(
  active: true,
  state: GuideFocusStates.running,
  exposureSec: 2,
  seq: 14,
  latest: GuideFocusSample(seq: 14, hfr: 2.31, stars: 6, peakAdu: 21000, fwhm: 3.9),
  bestHfr: 2.1,
  bestSeq: 9,
  recent: [GuideFocusSample(seq: 13, hfr: 2.31, stars: 6, peakAdu: 20000, fwhm: 4.0), GuideFocusSample(seq: 14, hfr: 2.31, stars: 6, peakAdu: 21000, fwhm: 3.9)],
);

final _png = Uint8List.fromList(const [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 248, 15, 4, 0, 9, 251, 3, 253, 227, 85, 242, 156, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]);

final _en = lookupAppLocalizations(const Locale('en'));

void main() {
  testWidgets('Smart Focus opens without what was refused the last time (#2491)', (tester) async {
    await tester.pumpWidget(_harness(
      autofocus: const AutofocusLive(actionError: 'refused'),
      guide: const GuideFocusLive(actionError: 'refused'),
      extra: [bahtinovFocusProvider.overrideWith(_RefusedBahtinov.new)],
    ));
    await tester.pump();
    final c = ProviderScope.containerOf(tester.element(find.byType(FocusingPane)));
    expect(c.read(autofocusLiveProvider).actionError, isNull);
    expect(c.read(guideFocusProvider).actionError, isNull);
    expect(c.read(bahtinovFocusProvider).actionError, isNull);
  });

  group('fits the window', () {
    // A 1080p laptop at 150 % leaves a ≈ 1280×640 window (the compact tier);
    // a 1470×956 MacBook Air ≈ 1470×860.
    for (final window in const [Size(1280, 640), Size(1366, 712), Size(1470, 860), Size(2560, 1400)]) {
      testWidgets('a completed run at ${window.width.toInt()}×${window.height.toInt()} needs no scroll', (t) async {
        final pane = await _window(t, window);
        await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: _completed, focusedThisSession: true), pane: pane));
        await t.pump();
        expect(_paneScroll(t), 0);
        expect(t.getSize(find.byType(VCurveChart)).height, greaterThanOrEqualTo(160));
      });

      testWidgets('a live guide loop at ${window.width.toInt()}×${window.height.toInt()} needs no scroll', (t) async {
        final pane = await _window(t, window);
        await t.pumpWidget(_harness(guide: const GuideFocusLive(status: _guideLive), pane: pane));
        await t.pump();
        await t.tap(find.text('Guide camera'));
        for (var i = 0; i < 10; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(_paneScroll(t), 0);
      });
    }

    testWidgets('the V-curve grows with the window', (t) async {
      final small = await _window(t, const Size(1280, 640));
      await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: _completed), pane: small));
      await t.pump();
      final laptop = t.getSize(find.byType(VCurveChart)).height;
      final big = await _window(t, const Size(2560, 1400));
      await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: _completed), pane: big));
      await t.pump();
      expect(t.getSize(find.byType(VCurveChart)).height, greaterThan(laptop * 1.5));
    });

    testWidgets('opening Details on a short window scrolls rather than overflows', (t) async {
      final pane = await _window(t, const Size(1280, 640));
      await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: _completed), pane: pane));
      await t.pump();
      await t.tap(find.text('Details'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(_paneScroll(t), greaterThan(0));
    });
  });

  testWidgets('idle pane shows both cards with the run button disabled without a focuser', (t) async {
    await t.pumpWidget(_harness());
    await t.pump();
    expect(find.text('Smart Focus'), findsOneWidget);
    expect(find.text('Main telescope'), findsOneWidget); // tab
    expect(find.text('Guide camera'), findsOneWidget); // tab
    expect(find.text('MAIN TELESCOPE'), findsOneWidget);
    expect(find.text('Not focused yet'), findsOneWidget);
    expect(find.text('No autofocus yet'), findsOneWidget);
    final run = t.widget<FilledButton>(find.widgetWithText(FilledButton, 'Run autofocus'));
    expect(run.onPressed, isNull, reason: 'no focuser connected');
    expect(find.byType(VCurveChart), findsNothing, reason: 'the empty state hides the chart');
    expect(find.text('GUIDE CAMERA'), findsNothing, reason: 'the guide card lives on its own tab');
    await t.tap(find.text('Guide camera'));
    await t.pumpAndSettle();
    expect(find.text('GUIDE CAMERA'), findsOneWidget);
    expect(find.text('Connect the guider first — the frames come through it.'), findsOneWidget);
  });

  testWidgets('a completed run shows the headline, tiles and details', (t) async {
    await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: _completed, focusedThisSession: true)));
    await t.pump();
    expect(find.text('In focus · HFR 1.42'), findsOneWidget);
    expect(find.text('HFR at focus'), findsOneWidget);
    expect(find.text('1.42'), findsOneWidget);
    expect(find.text('9850'), findsOneWidget);
    expect(find.text('Fit R²'), findsOneWidget);
    expect(find.text('0.980'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Run again'), findsOneWidget);
    // Secondary facts live behind Details.
    expect(find.text('4 of 5 (+1 coarse)'), findsNothing);
    await t.ensureVisible(find.text('Details'));
    await t.tap(find.text('Details'));
    await t.pumpAndSettle();
    expect(find.text('4 of 5 (+1 coarse)'), findsOneWidget);
    expect(find.text('10000 → 9850 (-150)'), findsOneWidget);
    expect(find.text('12.5 °C'), findsOneWidget);
    expect(find.text('classic · manual'), findsOneWidget);
  });

  testWidgets('a running run offers Cancel and reports the sweep phase', (t) async {
    const running = AutofocusRun(state: AutofocusRunStates.running, phase: 'sweep', totalSteps: 9, completedSteps: 3, sweepAttempt: 1);
    await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: running)));
    await t.pump();
    expect(find.widgetWithText(FilledButton, 'Cancel'), findsOneWidget);
    expect(find.text('Sweeping — probe 3 of 9'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('a run without a picture yet promises the first one, measurable or not', (t) async {
    const running = AutofocusRun(state: AutofocusRunStates.running, phase: 'coarse');
    await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: running)));
    await t.pump();
    expect(find.text('The first picture appears here.'), findsOneWidget);
  });

  testWidgets('a running Smart Focus run counts its shots in Progress', (t) async {
    const running = AutofocusRun(
      state: AutofocusRunStates.running,
      mode: 'smart',
      phase: 'smart',
      totalSteps: 5,
      completedSteps: 2,
      probes: [
        AutofocusProbe(index: 1, phase: 'smart', position: 10150, hfr: 1.95, stars: 42, kept: true),
        AutofocusProbe(index: 2, phase: 'smart', position: 10000, hfr: 1.7, stars: 42, kept: true),
      ],
    );
    await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: running)));
    await t.pump();
    expect(find.text('Smart Focus — shot 2 of 5'), findsOneWidget, reason: 'the shot budget comes from the daemon, never a hard-coded 3');
    expect(find.text('2 / 5'), findsOneWidget);
  });

  testWidgets('a failed run reads as a failure with its reason', (t) async {
    const failed = AutofocusRun(state: AutofocusRunStates.failed, reason: 'only 2 of 9 probes had measurable stars', restoredPosition: 10000);
    await t.pumpWidget(_harness(autofocus: const AutofocusLive(run: failed)));
    await t.pump();
    expect(find.text('Autofocus failed'), findsOneWidget);
    expect(find.text('Only 2 of 9 probes had measurable stars. The focuser is back at 10000.'), findsOneWidget);
    expect(find.text('Nothing measured'), findsOneWidget);
  });

  for (final state in [AutofocusRunStates.failed, AutofocusRunStates.cancelled]) {
    for (final window in const [Size(1280, 640), Size(800, 1200)]) {
      testWidgets('a $state run that measured nothing shows its advice beside its picture at ${window.width.toInt()} px', (t) async {
        final pane = await _window(t, window);
        final run = AutofocusRun(state: state, reason: 'no probe had measurable stars', probes: const [
          AutofocusProbe(index: 1, phase: 'coarse', position: 10000, hfr: 0, stars: 1, kept: false),
        ]);
        await t.pumpWidget(_harness(autofocus: AutofocusLive(run: run, frame: _png), pane: pane));
        await t.pump();
        expect(find.text('Nothing measured'), findsOneWidget);
        expect(find.textContaining('rough-focus by hand'), findsOneWidget);
        expect(find.byType(FocusFrameView), findsOneWidget);
        expect(find.byType(VCurveChart), findsNothing, reason: 'there is nothing to plot');
      });
    }
  }

  testWidgets('an OAG waits for the main telescope until told otherwise', (t) async {
    await t.pumpWidget(_harness(oag: true));
    await t.pump();
    await t.tap(find.text('Guide camera'));
    await t.pumpAndSettle();
    expect(find.textContaining('Focus the main telescope first'), findsOneWidget);
    expect(find.text('Already in focus'), findsOneWidget);
  });

  testWidgets('an OAG with the main scope focused this session is not gated', (t) async {
    await t.pumpWidget(_harness(oag: true, autofocus: const AutofocusLive(run: _completed, focusedThisSession: true)));
    await t.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget, reason: 'the main tab shows its check');
    await t.tap(find.text('Guide camera'));
    await t.pumpAndSettle();
    expect(find.textContaining('Focus the main telescope first'), findsNothing);
  });

  testWidgets('a readout already running shows the Bahtinov card over a pick of autofocus', (t) async {
    await t.pumpWidget(_harness(extra: [bahtinovFocusProvider.overrideWith(_Reading.new)]));
    await t.pump();
    expect(find.byType(BahtinovFocusCard), findsOneWidget);
  });

  testWidgets('a live guide loop shows Stop and the readout', (t) async {
    const status = GuideFocusStatus(
      active: true,
      state: GuideFocusStates.running,
      exposureSec: 2,
      seq: 14,
      latest: GuideFocusSample(seq: 14, hfr: 2.31, stars: 6, peakAdu: 21000, fwhm: 3.9),
      bestHfr: 2.1,
      bestSeq: 9,
      recent: [GuideFocusSample(seq: 13, hfr: 2.31, stars: 6, peakAdu: 20000, fwhm: 4.0), GuideFocusSample(seq: 14, hfr: 2.31, stars: 6, peakAdu: 21000, fwhm: 3.9)],
    );
    await t.pumpWidget(_harness(guide: const GuideFocusLive(status: status)));
    await t.pump();
    await t.tap(find.text('Guide camera'));
    // Not pumpAndSettle: the live tab's spinner animates forever.
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.widgetWithText(FilledButton, 'Stop'), findsOneWidget);
    expect(find.text('2.31'), findsOneWidget);
    expect(find.text('px · best so far 2.10'), findsOneWidget);
    expect(find.text('21.0k'), findsOneWidget); // peak ADU
    expect(find.text('Make a move'), findsOneWidget); // only two frames so far
    expect(find.text('Live · HFR 2.31'), findsOneWidget);
  });

  test('phaseText covers every phase', () {
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'coarse')), 'Finding rough focus…');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'sweep', totalSteps: 9, completedSteps: 2, sweepAttempt: 2)), contains('pass 2'));
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'fitting')), 'Fitting the curve…');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'moving')), 'Moving to best focus…');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'confirming')), 'Confirming focus…');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'running', phase: 'backlash')), 'Measuring focuser backlash…');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'complete', finalPosition: 1, finalHfr: 1.5, durationSeconds: 120)), 'In focus at 1 — HFR 1.50 in 2m 00s');
    expect(MainFocusCard.phaseText(_en, const AutofocusRun(state: 'cancelled', restoredPosition: 5)), 'Canceled — focuser restored to 5');
  });

  testWidgets('a bracket-confirmed Smart run shows the calibration curve without an R²', (t) async {
    const run = AutofocusRun(
      state: 'complete', mode: 'smart', finalPosition: 29463, finalHfr: 0.98, finalStars: 285,
      fit: AutofocusFit(algorithm: 'calibration', rSquared: 1, bestPosition: 29463, predictedHfr: 0.96, withinSampledRange: true, curve: []),
    );
    await t.pumpWidget(MaterialApp(home: Scaffold(body: StatRow(tiles: MainFocusCard.tilesFor(_en, run)))));
    final r2 = find.ancestor(of: find.text('Fit R²'), matching: find.byType(StatTile));
    expect(find.descendant(of: r2, matching: find.text('—')), findsOneWidget);
    expect(MainFocusCard.weakFitText(_en, run), isNull);
  });

  test('headlineFor says the state in words', () {
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun()).$1, 'Not focused yet');
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun(state: 'complete', finalHfr: 1.5)).$1, 'In focus · HFR 1.50');
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun(state: 'complete')).$1, 'In focus');
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun(state: 'failed')).$1, 'Autofocus failed');
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun(state: 'cancelled')).$1, 'Canceled', reason: 'US English');
    expect(MainFocusCard.headlineFor(_en, const AutofocusRun(state: 'running', phase: 'moving')).$1, 'Moving to best focus…');
  });

  test('guide headlineFor turns green against the expected HFR, live and after a stop', () {
    const sample = GuideFocusSample(seq: 9, hfr: 0.8, stars: 10, peakAdu: 60000, fwhm: 1.5);
    const live = GuideFocusStatus(active: true, state: 'running', bestHfr: 0.68, expectedHfr: 0.7, latest: sample);
    final liveLine = GuideFocusCard.headlineFor(_en, live, gated: false, blocked: false);
    expect(liveLine.$1, 'Live · HFR 0.80 — in focus');
    expect(liveLine.$2, AraColors.accentConnected);
    const stopped = GuideFocusStatus(active: false, state: 'stopped', bestHfr: 0.68, expectedHfr: 0.7, latest: sample);
    final stoppedLine = GuideFocusCard.headlineFor(_en, stopped, gated: false, blocked: false);
    expect(stoppedLine.$1, 'In focus · best HFR 0.68');
    expect(stoppedLine.$2, AraColors.accentConnected);
    expect(stopped.focusedThisSession, isTrue);
    const selfStopped = GuideFocusStatus(active: false, state: 'stopped', bestHfr: 0.68, latest: sample, stopReason: 'in_focus');
    final selfLine = GuideFocusCard.headlineFor(_en, selfStopped, gated: false, blocked: false);
    expect(selfLine.$1, 'In focus — held, stopped · best HFR 0.68');
    expect(selfLine.$2, AraColors.accentConnected);
    expect(selfStopped.focusedThisSession, isTrue, reason: 'the daemon\'s own stop is the verdict even without a target');
    expect(const GuideFocusStatus(active: false, state: 'stopped', bestHfr: 1.2, expectedHfr: 0.7).focusedThisSession, isFalse);
    expect(const GuideFocusStatus(active: false, state: 'stopped', bestHfr: 0.68).focusedThisSession, isFalse, reason: 'no target, no verdict');
  });

  test('guide headlineFor covers idle, gated, blocked, live and stopped', () {
    expect(GuideFocusCard.headlineFor(_en, GuideFocusStatus.idle, gated: false, blocked: false).$1, 'Ready to focus');
    expect(GuideFocusCard.headlineFor(_en, GuideFocusStatus.idle, gated: true, blocked: false).$1, 'Waiting for the main telescope');
    expect(GuideFocusCard.headlineFor(_en, GuideFocusStatus.idle, gated: false, blocked: true).$1, 'Not ready');
    expect(GuideFocusCard.headlineFor(_en, const GuideFocusStatus(active: true, state: 'running'), gated: false, blocked: false).$1, 'Starting…');
    const live = GuideFocusStatus(active: true, state: 'running', bestHfr: 2.0, latest: GuideFocusSample(seq: 3, hfr: 2.0, stars: 5, peakAdu: 1, fwhm: 3));
    expect(GuideFocusCard.headlineFor(_en, live, gated: false, blocked: false).$1, 'Live · HFR 2.00 — best so far');
    const stopped = GuideFocusStatus(state: 'stopped', bestHfr: 2.0, latest: GuideFocusSample(seq: 3, hfr: 2.4, stars: 5, peakAdu: 1, fwhm: 3));
    expect(GuideFocusCard.headlineFor(_en, stopped, gated: false, blocked: false).$1, 'Stopped · best HFR 2.00');
    expect(GuideFocusCard.headlineFor(_en, const GuideFocusStatus(state: 'error'), gated: false, blocked: false).$1, 'Stopped on an error');
  });

  test('failureText reads as sentences', () {
    expect(MainFocusCard.failureText(_en, const AutofocusRun(state: 'failed', reason: 'curve fit unusable', restoredPosition: 7)),
        'Curve fit unusable. The focuser is back at 7.');
    expect(MainFocusCard.failureText(_en, const AutofocusRun(state: 'failed', reason: 'focuser is not connected')),
        'Focuser is not connected.');
    expect(MainFocusCard.failureText(_en, const AutofocusRun(state: 'failed')), 'Autofocus failed — see Support → Logs.');
  });

  group('guideFocusHint', () {
    GuideFocusSample sample(int seq, double hfr, {int stars = 5}) =>
        GuideFocusSample(seq: seq, hfr: hfr, stars: stars, peakAdu: 1, fwhm: 3);
    GuideFocusStatus status(List<double> hfrs, {double? best}) => GuideFocusStatus(
          active: true,
          state: 'running',
          latest: sample(hfrs.length, hfrs.last),
          bestHfr: best ?? hfrs.reduce((a, b) => a < b ? a : b),
          recent: [for (var i = 0; i < hfrs.length; i++) sample(i + 1, hfrs[i])],
        );

    test('waits before the first frame', () {
      expect(guideFocusHint(_en, const GuideFocusStatus(active: true, state: 'running')).advice, TurnAdvice.wait);
    });
    test('no stars is its own advice', () {
      final s = GuideFocusStatus(active: true, state: 'running', latest: sample(1, 0, stars: 0));
      expect(guideFocusHint(_en, s).advice, TurnAdvice.noStars);
    });
    test('a falling HFR says keep turning the same way', () {
      final h = guideFocusHint(_en, status([4.0, 3.6, 3.2, 2.9, 2.6, 2.4], best: 1.5));
      expect(h.advice, TurnAdvice.keepGoing);
      expect(h.title, 'Keep going');
      expect(h.detail, contains('Same way you just moved'));
      expect(h.detail, contains('big moves'), reason: '2.4 is far above the best of 1.5');
    });
    test('a rising HFR says turn back', () {
      final h = guideFocusHint(_en, status([1.6, 1.7, 1.8, 1.9, 2.0, 2.1], best: 1.55));
      expect(h.advice, TurnAdvice.turnBack);
      expect(h.title, 'Go back');
      expect(h.detail, contains('other way'));
      expect(h.detail, contains('small moves'));
    });
    test('within a few percent of the best is "sharpest so far"', () {
      expect(guideFocusHint(_en, status([2.0, 1.8, 1.6, 1.52, 1.5, 1.51])).advice, TurnAdvice.atBest);
    });
    test('a flat trend holds', () {
      expect(guideFocusHint(_en, status([2.0, 2.01, 1.99, 2.0, 2.0, 2.01], best: 1.8)).advice, TurnAdvice.hold);
    });
    test('too few frames asks for a first turn', () {
      expect(guideFocusHint(_en, status([2.0, 2.2], best: 1.5)).advice, TurnAdvice.hold);
    });
    test('at or under the expected in-focus HFR is "In focus", whatever the trend', () {
      // A guide scope at 6.4"/px sits at the detector floor (0.70): 0.76 with ±0.05 jitter
      // used to flip between Keep going and Go back while the focuser never moved.
      final s = GuideFocusStatus(
        active: true,
        state: 'running',
        latest: sample(6, 0.81),
        bestHfr: 0.75,
        expectedHfr: 0.7,
        recent: [for (final (i, h) in [0.76, 0.75, 0.8, 0.74, 0.79, 0.81].indexed) sample(i + 1, h)],
      );
      final h = guideFocusHint(_en, s);
      expect(h.advice, TurnAdvice.atBest);
      expect(h.title, 'In focus');
      expect(h.detail, contains('0.70 px'));
    });
    test('well above the expected HFR still reads the trend', () {
      final s = GuideFocusStatus(
        active: true,
        state: 'running',
        latest: sample(6, 2.4),
        bestHfr: 1.5,
        expectedHfr: 0.7,
        recent: [for (final (i, h) in [4.0, 3.6, 3.2, 2.9, 2.6, 2.4].indexed) sample(i + 1, h)],
      );
      expect(guideFocusHint(_en, s).advice, TurnAdvice.keepGoing);
    });
    test('the stellavita guide scope left alone reads steady and sharpest, not turn advice', () {
      // 2026-12-18, 6.45″/px, focuser untouched: ±5% frame to frame. Every frame used to flip the advice.
      const hfrs = [1.32, 1.35, 1.26, 1.31, 1.29, 1.26, 1.34, 1.26, 1.3, 1.34, 1.38, 1.3, 1.38, 1.28, 1.33, 1.28, 1.38];
      for (var n = 7; n <= hfrs.length; n++) {
        final run = hfrs.sublist(0, n);
        final h = guideFocusHint(_en, status(run, best: 1.257));
        expect(h.advice, isNot(anyOf(TurnAdvice.keepGoing, TurnAdvice.turnBack)), reason: 'after frame $n');
      }
    });
    test('single-frame jitter on a flat run does not become advice', () {
      expect(guideFocusHint(_en, status([2.0, 2.08, 1.96, 2.02, 2.1, 1.95, 2.07], best: 1.8)).advice, TurnAdvice.hold);
    });
  });

  group('stepSizeText + Details', () {
    test('names the source in words', () {
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun(stepSize: 23, stepSizeSource: 'measured')), '23 · auto, from the last V-curve');
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun(stepSize: 23, stepSizeSource: 'cfz')), contains('focuser step size'));
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun(stepSize: 50, stepSizeSource: 'default')), contains('first sweep'));
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun(stepSize: 50, stepSizeSource: 'manual')), '50 · manual');
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun(stepSize: 50)), '50');
      expect(MainFocusCard.stepSizeText(_en, const AutofocusRun()), '—');
    });
    test('Details carries the step size only once a sweep resolved one', () {
      expect(MainFocusCard.detailsFor(_en, _completed).map((r) => r.$1), isNot(contains('Step size')));
      final sized = AutofocusRun(state: 'complete', stepSize: 23, stepSizeSource: 'measured', probes: _completed.probes);
      final row = MainFocusCard.detailsFor(_en, sized).firstWhere((r) => r.$1 == 'Step size');
      expect(row.$2, '23 · auto, from the last V-curve');
    });
  });

  group('weakFitText', () {
    AutofocusProbe fine(int i, int pos, double hfr) =>
        AutofocusProbe(index: i, phase: 'fine', position: pos, hfr: hfr, stars: 30, kept: true);
    // The rig's 04:45 sweep: a narrow V with flat wings around HFR 4, bottom 1.21.
    final rig = AutofocusRun(
      state: 'complete',
      finalPosition: 29372,
      finalHfr: 1.21,
      fit: const AutofocusFit(algorithm: 'hyperbolic', rSquared: 0.568, bestPosition: 29372, predictedHfr: 1.94, withinSampledRange: true, curve: []),
      probes: [
        fine(1, 29660, 3.2), fine(2, 29610, 3.6), fine(3, 29560, 4.07), fine(4, 29510, 3.07), fine(5, 29460, 1.74),
        fine(6, 29410, 1.40), fine(7, 29360, 1.21), fine(8, 29310, 1.98), fine(9, 29260, 3.48), fine(10, 29210, 4.06),
        fine(11, 29160, 3.08), fine(12, 29110, 3.66), fine(13, 29060, 4.02), fine(14, 29010, 3.97), fine(15, 28960, 3.75),
      ],
    );
    test('a plateau-wing sweep with a manual step size suggests a smaller one', () {
      final text = MainFocusCard.weakFitText(_en, rig)!;
      expect(text, contains('R² 0.57'));
      expect(text, contains('A smaller step size would'));
    });
    test('a plateau-wing sweep with an automatic step size says the next run shrinks it', () {
      final auto = AutofocusRun(
        state: 'complete',
        finalPosition: rig.finalPosition,
        finalHfr: rig.finalHfr,
        fit: rig.fit,
        probes: rig.probes,
        stepSize: 50,
        stepSizeSource: 'default',
      );
      final text = MainFocusCard.weakFitText(_en, auto)!;
      expect(text, contains('R² 0.57'));
      expect(text, contains('sizes the next sweep'));
      expect(text, isNot(contains('will use a smaller step size')), reason: 'no promise: the width may not be measurable');
      expect(text, isNot(contains('A smaller step size would')));
    });
    test('a good fit says nothing', () {
      expect(MainFocusCard.weakFitText(_en, _completed), isNull, reason: 'R² 0.98');
    });
    test('a weak fit without a plateau blames the sky', () {
      final noisy = AutofocusRun(
        state: 'complete',
        fit: const AutofocusFit(algorithm: 'parabolic', rSquared: 0.6, bestPosition: 100, predictedHfr: 2, withinSampledRange: true, curve: []),
        probes: [fine(1, 0, 4.0), fine(2, 50, 2.5), fine(3, 100, 3.0), fine(4, 150, 2.2), fine(5, 200, 1.5), fine(6, 250, 2.8)],
      );
      expect(MainFocusCard.weakFitText(_en, noisy), contains('cloud'));
    });
    test('a failed run says nothing here', () {
      expect(MainFocusCard.weakFitText(_en, const AutofocusRun(state: 'failed')), isNull);
    });
  });

  testWidgets('#1139 a collimation verdict draws the donut card under the tiles; a running run hides it', (t) async {
    final verdict = CollimationVerdict(
      severity: CollimationSeverity.slight,
      offsetPercent: 12.0,
      directionDegrees: 90,
      starsUsed: 14,
      atUtc: DateTime.utc(2026, 10, 13, 2),
    );
    await t.pumpWidget(_harness(autofocus: AutofocusLive(run: _completed, focusedThisSession: true, collimation: verdict)));
    await t.pump();
    expect(find.byType(CollimationCard), findsOneWidget);
    expect(find.text('Slight miscollimation detected'), findsOneWidget);
    expect(find.textContaining('12.0 % of the star\'s width off center, toward 6 o\'clock in the picture'), findsOneWidget);
    expect(find.textContaining('collimation procedure'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_harness(autofocus: AutofocusLive(run: _completed, focusedThisSession: true)));
    await t.pump();
    expect(find.byType(CollimationCard), findsNothing, reason: 'no verdict → no card');

    // A verdict still in memory while the NEXT run is sweeping stays hidden:
    // the probes are the story now, and the verdict belongs to the last run.
    const running = AutofocusRun(state: AutofocusRunStates.running, phase: 'sweep', totalSteps: 9, completedSteps: 3, sweepAttempt: 1);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_harness(autofocus: AutofocusLive(run: running, collimation: verdict)));
    await t.pump();
    expect(find.byType(CollimationCard), findsNothing, reason: 'running run → verdict hidden');
  });

  testWidgets('#1134 the card names the picture the clock position belongs to', (t) async {
    Future<void> show(CollimationSeverity severity, int? position) async {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_harness(
        autofocus: AutofocusLive(
          run: _completed,
          focusedThisSession: true,
          collimation: CollimationVerdict(
            severity: severity,
            offsetPercent: 8,
            directionDegrees: 0,
            starsUsed: 9,
            focuserPosition: position,
            atUtc: DateTime.utc(2026, 10, 13, 2),
          ),
        ),
      ));
      await t.pump();
    }

    await show(CollimationSeverity.slight, 10400);
    expect(find.textContaining('picture taken at focuser position 10400. On the other side of focus'), findsOneWidget);
    await show(CollimationSeverity.slight, null);
    expect(find.textContaining('focuser position'), findsNothing, reason: 'an older daemon does not say');
    await show(CollimationSeverity.good, 10400);
    expect(find.textContaining('focuser position'), findsNothing, reason: 'nothing to turn');
  });

  testWidgets('#2363 Full: a size that is a lower limit says "at least", in both languages', (t) async {
    final semantics = t.ensureSemantics();
    final verdict = CollimationVerdict(
      severity: CollimationSeverity.slight,
      offsetPercent: 10,
      directionDegrees: 0,
      starsUsed: 9,
      atLeast: true,
      atUtc: DateTime.utc(2026, 12, 30),
    );
    for (final (locale, headline, size, advice, spoken) in [
      (const Locale('en'), 'Miscollimation detected, slight or more', 'is at least 10.0 % of',
          'It can be more than slight: check the collimation before you continue.', 'at least 10.0 percent off center'),
      (_ptBr, 'Descolimação detectada, leve ou maior', 'deslocado pelo menos 10,0 % da',
          'Pode ser mais do que leve: confira a colimação antes de continuar.', 'deslocado pelo menos 10,0 por cento'),
    ]) {
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_harness(locale: locale, autofocus: AutofocusLive(run: _completed, focusedThisSession: true, collimation: verdict)));
      await t.pump();
      expect(find.text(headline), findsOneWidget);
      expect(find.textContaining(size), findsOneWidget);
      expect(find.text(advice), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(spoken)), findsOneWidget);
    }
    semantics.dispose();
  });

  testWidgets('#1139 a good verdict reads green with nothing to do', (t) async {
    final verdict = CollimationVerdict(
      severity: CollimationSeverity.good,
      offsetPercent: 2.1,
      directionDegrees: 0,
      starsUsed: 30,
      atUtc: DateTime.utc(2026, 10, 13, 2),
    );
    await t.pumpWidget(_harness(autofocus: AutofocusLive(run: _completed, focusedThisSession: true, collimation: verdict)));
    await t.pump();
    expect(find.text('Collimation looks good'), findsOneWidget);
    expect(find.textContaining('collimation procedure'), findsNothing);
    expect(CollimationCard.colorFor(CollimationSeverity.good), AraColors.accentConnected);
  });

  group('in Brazilian Portuguese (#1751)', () {
    final picture = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNgAAAAAgABSK+kcQAAAABJRU5ErkJggg==');
    List<String> page(WidgetTester t) => wordsIn(t, find.byType(FocusingPane));
    // Not pumpAndSettle: a live tab's spinner animates forever.
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('the Smart Focus page is in Brazilian Portuguese', (t) async {
      await _window(t, const Size(1500, 3300));
      await t.pumpWidget(_harness(locale: _ptBr));
      await settle(t);
      expect(page(t), [
        'Smart Focus',
        'Primeiro o telescópio principal, depois a câmera de guiagem.',
        'Telescópio principal',
        'Câmera de guiagem',
        'TELESCÓPIO PRINCIPAL',
        'Foco automático',
        'Máscara de Bahtinov',
        'Ainda sem foco',
        'Nenhum focalizador conectado',
        'Executar foco automático',
        'Nenhum foco automático ainda',
        'Conecte um focalizador e execute o foco automático para ver a curva em V, as estatísticas e o campo em foco.',
      ]);
      expect(find.byTooltip('Configurações do foco automático'), findsOneWidget);
    });

    testWidgets('a finished autofocus run and its details are in Brazilian Portuguese', (t) async {
      await _window(t, const Size(1500, 3300));
      final verdict = CollimationVerdict(
          severity: CollimationSeverity.slight, offsetPercent: 12, directionDegrees: 90, starsUsed: 14, atUtc: DateTime.utc(2026, 10, 13, 2));
      const run = AutofocusRun(
        state: AutofocusRunStates.complete, mode: 'classic', trigger: 'sequence', startPosition: 10000, finalPosition: 9850,
        finalHfr: 1.42, finalStars: 41, filter: 'L', focuserTemperatureC: 12.5, totalSteps: 9, completedSteps: 9,
        durationSeconds: 95, stepSize: 100, stepSizeSource: 'measured', framePosition: 9850, frameHfr: 1.42,
        probes: [
          AutofocusProbe(index: 1, phase: 'coarse', position: 10000, hfr: 6.1, stars: 0, kept: true),
          AutofocusProbe(index: 2, phase: 'fine', position: 10250, hfr: 3.1, stars: 38, kept: true),
          AutofocusProbe(index: 3, phase: 'fine', position: 9850, hfr: 1.45, stars: 41, kept: true),
          AutofocusProbe(index: 4, phase: 'fine', position: 9450, hfr: 0, stars: 1, kept: false),
        ],
        fit: AutofocusFit(
          algorithm: 'hyperbolic', rSquared: 0.98, bestPosition: 9851, predictedHfr: 1.44, withinSampledRange: false,
          curve: [AutofocusCurvePoint(9450, 3.0), AutofocusCurvePoint(9850, 1.44), AutofocusCurvePoint(10250, 3.0)],
        ),
      );
      await t.pumpWidget(_harness(
        locale: _ptBr,
        autofocus: AutofocusLive(run: run, frame: picture, focusedThisSession: true, collimation: verdict),
        extra: [focuserProvider.overrideWith(_Focuser.new)],
      ));
      await settle(t);
      await t.ensureVisible(find.text('Detalhes'));
      await t.tap(find.text('Detalhes'));
      await settle(t);
      final card = page(t);
      expect(card.sublist(card.indexOf('Máscara de Bahtinov') + 1), [
        'Em foco · HFR 1,42',
        'Focalizador em 12000 · 12,5 °C · EAF',
        'Executar de novo',
        'Parar',
        'HFR no foco',
        'px',
        'Melhor posição',
        'Estrelas',
        'R² do ajuste',
        'Leve descolimação detectada',
        'O meio escuro das estrelas fora de foco está deslocado 12,0 % da largura da estrela na direção das 6 horas '
            'na imagem (14 estrelas).',
        'Consulte o procedimento de colimação do seu telescópio.',
        'Posição do focalizador',
        'HFR (px)',
        'EM FOCO',
        'em 9850 · HFR 1,42',
        'Detalhes',
        'Pontos usados',
        '2 de 3 (+1 de foco aproximado)',
        'Tamanho do passo',
        '100 · auto, pela última curva em V',
        'Ajuste',
        'hiperbólico · fora da varredura',
        'HFR previsto',
        'Posição inicial → final',
        'Temperatura do focalizador',
        '12,5 °C',
        'Filtro',
        'L',
        'Modo · acionamento',
        'clássico · sequência',
        'Duração',
        '1 min 35 s',
      ]);
      expect(find.text('0,980'), findsOneWidget, reason: 'a decimal comma, as Brazil writes it');
    });

    testWidgets('a running and a canceled autofocus are in Brazilian Portuguese', (t) async {
      await _window(t, const Size(1500, 3300));
      const running = AutofocusRun(
        state: AutofocusRunStates.running, mode: 'smart', phase: 'smart', totalSteps: 5, completedSteps: 2, framePosition: 10150,
        probes: [AutofocusProbe(index: 1, phase: 'smart', position: 10150, hfr: 1.95, stars: 42, kept: true)],
      );
      await t.pumpWidget(_harness(
          locale: _ptBr, autofocus: AutofocusLive(run: running, frame: picture), extra: [focuserProvider.overrideWith(_Focuser.new)]));
      await settle(t);
      var card = page(t);
      expect(card.sublist(card.indexOf('Máscara de Bahtinov') + 1), [
        'Smart Focus — imagem 2 de 5',
        'Focalizador em 12000 · 12,5 °C · EAF',
        'Cancelar',
        'HFR mais recente',
        'px',
        'Posição do ponto',
        'Estrelas',
        'Progresso',
        'Posição do focalizador',
        'HFR (px)',
        'MEDIÇÃO',
        'em 10150',
        'Detalhes',
      ]);
      expect(find.byTooltip('Pare primeiro o foco em andamento'), findsOneWidget);

      await t.pumpWidget(const SizedBox());
      const cancelled = AutofocusRun(state: AutofocusRunStates.cancelled, restoredPosition: 10000);
      await t.pumpWidget(_harness(locale: _ptBr, autofocus: const AutofocusLive(run: cancelled)));
      await settle(t);
      card = page(t);
      expect(card.sublist(card.indexOf('Máscara de Bahtinov') + 1), [
        'Cancelado',
        'Nenhum focalizador conectado',
        'Executar foco automático',
        'O foco automático foi cancelado. O focalizador voltou para 10000.',
        'Nada medido',
        'Nenhum ponto teve estrelas suficientes para o gráfico. Confira o céu e a exposição, aproxime o foco à mão e execute de novo.',
        'Detalhes',
      ]);
    });

    testWidgets('the guide camera page is in Brazilian Portuguese, before a start and live', (t) async {
      await _window(t, const Size(1500, 3300));
      Future<List<String>> guideCard(Widget pane) async {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(pane);
        await settle(t);
        await t.tap(find.text('Câmera de guiagem'));
        await settle(t);
        final all = page(t);
        return all.sublist(all.indexOf('CÂMERA DE GUIAGEM') + 1);
      }

      expect(await guideCard(_harness(locale: _ptBr, oag: true, extra: [guiderStatusProvider.overrideWith(_Guider.new)])), [
        'Aguardando o telescópio principal',
        'Guia fora do eixo — compartilha o foco do telescópio principal. '
            'Gire o focalizador helicoidal do OAG em movimentos pequenos e veja o número cair.',
        '1 s', '2 s', '3 s', '5 s',
        'Iniciar foco ao vivo',
        'Foque o telescópio principal primeiro — um guia fora do eixo vê o mesmo plano focal, '
            'então o HFR dele só vale depois que o principal estiver em foco.',
        'Já está em foco',
        'Assistente de Guiagem…',
        'Nenhum foco ao vivo ainda',
        'Inicie o foco ao vivo para ver a câmera de guiagem, o HFR e o gráfico enquanto você gira o focalizador.',
      ]);

      expect(await guideCard(_harness(locale: _ptBr, guide: GuideFocusLive(status: _guideLive, frame: picture))), [
        'Ao vivo · HFR 2,31',
        'Luneta guia — deslize a câmera no tubo, ou gire o focalizador, em movimentos pequenos e veja o número cair.',
        '1 s', '2 s', '3 s', '5 s',
        'Parar',
        'AO VIVO',
        'quadro 14',
        'HFR',
        'px · melhor até agora 2,10',
        'Faça um movimento',
        'Para dentro ou para fora, movimentos pequenos — e veja para onde o número vai.',
        'Estrelas',
        'Pico',
        '21,0k',
        'FWHM',
        'Quadros',
        'quadros',
        'HFR (px)',
      ]);
      expect(t.widget<StatusBlink>(find.byType(StatusBlink)).on, isTrue, reason: 'the camera works, whatever the tag is called');
    });

    testWidgets('a stopped guide camera is in Brazilian Portuguese, its tag no longer blinking', (t) async {
      await _window(t, const Size(1500, 3300));
      final stopped = GuideFocusStatus(state: GuideFocusStates.stopped, seq: 14, latest: _guideLive.latest, recent: _guideLive.recent, expectedHfr: 2);
      await t.pumpWidget(_harness(locale: _ptBr, guide: GuideFocusLive(status: stopped, frame: picture)));
      await settle(t);
      await t.tap(find.text('Câmera de guiagem'));
      await settle(t);
      expect(find.text('Iniciar de novo'), findsOneWidget);
      expect(find.text('ÚLTIMO'), findsOneWidget);
      expect(find.text('px · melhor até agora — · em foco ≤ 2,00'), findsOneWidget);
      expect(t.widget<StatusBlink>(find.byType(StatusBlink)).on, isFalse);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_harness(locale: _ptBr, guide: const GuideFocusLive(status: _guideLive)));
      await settle(t);
      await t.tap(find.text('Câmera de guiagem'));
      await settle(t);
      expect(find.text('Aguardando o primeiro quadro de guiagem…'), findsOneWidget);
    });

    test('where the step size came from, the curve and what started the run read in Brazilian Portuguese', () {
      final pt = lookupAppLocalizations(_ptBr);
      String step(String source) => MainFocusCard.stepSizeText(pt, AutofocusRun(stepSize: 23, stepSizeSource: source));
      expect([for (final s in ['measured', 'cfz', 'default', 'manual']) step(s)], [
        '23 · auto, pela última curva em V',
        '23 · auto, pelo passo do focalizador e pela óptica',
        '23 · auto, primeira varredura com o valor do perfil',
        '23 · manual',
      ]);
      Map<String, String> details(String algorithm, String mode, String trigger) => {
            for (final (name, value) in MainFocusCard.detailsFor(
                pt,
                AutofocusRun(
                  state: 'complete', mode: mode, trigger: trigger, probes: _completed.probes.sublist(1),
                  fit: AutofocusFit(algorithm: algorithm, rSquared: 1, bestPosition: 1, predictedHfr: 1.44, withinSampledRange: true, curve: const []),
                )))
              name: value,
          };
      final offsets = details('parabolic', 'smart', 'offset calibration');
      expect(offsets['Ajuste'], 'parabólico');
      expect(offsets['Modo · acionamento'], 'smart · calibração de offsets');
      expect(offsets['Pontos usados'], '4 de 5');
      expect(offsets['HFR previsto'], '1,44');
      final unknown = details('trendlines', 'classic', 'some_new_trigger');
      expect(unknown['Ajuste'], 'trendlines', reason: 'a word the app does not know shows as the rig sent it');
      expect(unknown['Modo · acionamento'], 'clássico · some_new_trigger');
      expect(details('calibration', 'smart', 'manual')['Ajuste'], 'calibração');
    });

    for (final window in const [Size(1280, 640), Size(1366, 712)]) {
      testWidgets('the focus pages still fit ${window.width.toInt()}×${window.height.toInt()} in Brazilian Portuguese', (t) async {
        final pane = await _window(t, window);
        await t.pumpWidget(_harness(
            locale: _ptBr, autofocus: const AutofocusLive(run: _completed, focusedThisSession: true), guide: const GuideFocusLive(status: _guideLive), pane: pane));
        await settle(t);
        expect(find.text('Executar de novo'), findsOneWidget);
        expect(_paneScroll(t), 0);
        expect(t.getSize(find.byType(VCurveChart)).height, greaterThanOrEqualTo(160));
        await t.tap(find.text('Câmera de guiagem'));
        await settle(t);
        expect(find.text('Faça um movimento'), findsOneWidget);
        expect(_paneScroll(t), 0);
        expect(t.takeException(), isNull);
      });
    }

    // Sizes on the page need the letters the app draws. This group stays the last of the file: the font it loads stays.
    group('with real letters', () {
      setUpAll(loadRealFonts);

      Future<void> finished(WidgetTester t, {required Size window, required double textScale, String stepSizeSource = 'default'}) async {
        final pane = await _window(t, window);
        t.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final run = AutofocusRun(
          state: AutofocusRunStates.complete, mode: 'classic', trigger: 'offset calibration', startPosition: 10000, finalPosition: 10150,
          finalHfr: 1.42, finalStars: 41, filter: 'L', focuserTemperatureC: 12.5, totalSteps: 9, completedSteps: 9, durationSeconds: 95,
          stepSize: 100, stepSizeSource: stepSizeSource, framePosition: 10150, frameHfr: 1.42, probes: _completed.probes, fit: _completed.fit,
        );
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_harness(locale: _ptBr, autofocus: AutofocusLive(run: run, frame: picture, focusedThisSession: true), pane: pane));
        await settle(t);
      }

      for (final source in ['default', 'cfz']) {
        testWidgets('the details of a run have room on a narrow card in Brazilian Portuguese, step size from $source', (t) async {
          for (final textScale in const [1.0, 2.0]) {
            await finished(t, window: const Size(744, 1133), textScale: textScale, stepSizeSource: source);
            await t.ensureVisible(find.text('Detalhes'));
            await t.tap(find.text('Detalhes'));
            await settle(t);
            expect(t.takeException(), isNull, reason: 'at $textScale x text');
            final details = find.descendant(of: find.byType(DetailsDisclosure), matching: find.byType(Text));
            expect(details, findsNWidgets(1 + 2 * 9));
            for (final text in details.evaluate()) {
              final words = text.findRenderObject()! as RenderParagraph;
              expect(words.size.width, greaterThanOrEqualTo(words.getMinIntrinsicWidth(double.infinity)),
                  reason: 'no word of "${(text.widget as Text).data}" is broken at $textScale x text');
            }
          }
        });
      }

      testWidgets('the caption stays inside the autofocus picture at large text in Brazilian Portuguese', (t) async {
        await finished(t, window: const Size(1280, 640), textScale: 2);
        final view = t.getRect(find.byType(FocusFrameView));
        expect(view.expandToInclude(t.getRect(find.text('em 10150 · HFR 1,42'))), view);
        expect(t.takeException(), isNull);
      });

      for (final width in const [382.0, 1108.0]) {
        testWidgets('the advice after a run that measured nothing has room at large text in Brazilian Portuguese, ${width.toInt()} px page', (t) async {
          final pane = await _window(t, Size(width + 362, 860));
          t.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          const failed = AutofocusRun(state: AutofocusRunStates.failed, reason: 'no probe had measurable stars', probes: [
            AutofocusProbe(index: 1, phase: 'coarse', position: 10000, hfr: 0, stars: 1, kept: false),
          ]);
          await t.pumpWidget(_harness(locale: _ptBr, autofocus: AutofocusLive(run: failed, frame: picture), pane: pane));
          await settle(t);
          expect(t.takeException(), isNull);
          expect(t.getRect(find.textContaining('Nenhum ponto teve estrelas')).bottom, lessThanOrEqualTo(t.getRect(find.byType(DetailsDisclosure)).top));
        });
      }

      testWidgets('the notice to focus the main telescope first is readable on a narrow card in Brazilian Portuguese', (t) async {
        final pane = await _window(t, const Size(744, 1133));
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        for (final textScale in const [1.0, 2.0]) {
          t.platformDispatcher.textScaleFactorTestValue = textScale;
          await t.pumpWidget(const SizedBox());
          await t.pumpWidget(_harness(locale: _ptBr, oag: true, pane: pane));
          await settle(t);
          await t.ensureVisible(find.text('Câmera de guiagem')); // the tabs scroll at large text
          await settle(t);
          await t.tap(find.text('Câmera de guiagem'));
          await settle(t);
          expect(t.takeException(), isNull, reason: 'at $textScale x text');
          final notice = find.widgetWithText(InlineNotice, 'Já está em foco');
          final words = t.renderObject<RenderParagraph>(find.descendant(of: notice, matching: find.textContaining('Foque o telescópio')));
          expect(words.size.width, greaterThan(t.getSize(notice).width * 0.7), reason: 'the sentence has the width of the notice at $textScale x text');
          expect(words.size.width, greaterThanOrEqualTo(words.getMinIntrinsicWidth(double.infinity)), reason: 'no word is broken at $textScale x text');
        }
      });
    });
  });
}

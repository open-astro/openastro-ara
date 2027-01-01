import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:openastroara/l10n/app_localizations.dart';
import 'package:openastroara/l10n/app_localizations_en.dart';
import 'package:openastroara/l10n/app_localizations_pt.dart';
import 'package:openastroara/l10n_delegates.dart';
import 'package:openastroara/models/guider_live.dart';
import 'package:openastroara/models/guider_status.dart';
import 'package:openastroara/models/guiding_tune.dart';
import 'package:openastroara/models/mount_status.dart';
import 'package:openastroara/services/equipment_device_api.dart';
import 'package:openastroara/services/guiding_tune_api.dart';
import 'package:openastroara/services/refusal.dart';
import 'package:openastroara/state/equipment/mount_state.dart';
import 'package:openastroara/state/equipment/live_reading.dart' show OldReading;
import 'package:openastroara/state/guider/guider_live_state.dart';
import 'package:openastroara/state/guider/guider_state.dart';
import 'package:openastroara/state/guider/guiding_tune_state.dart';
import 'package:openastroara/widgets/guider/guiding_step_card.dart';
import 'package:openastroara/widgets/imaging/guider_advanced_dialog.dart';

import '../../both_looks/fake_rig.dart' show onePixel;

final _l10n = AppLocalizationsEn();

const _applied = GuidingTuneApplied(
  exposureMs: 1000,
  minMoveRaPx: 0.2,
  decGuideMode: 'north',
  backlashEnabled: true,
  backlashPulseMs: 420,
  decAlgorithm: 'Lowpass2',
  ditherRaOnly: true,
  canUndo: true,
);

const _done = GuidingTune(
  state: 'done',
  readyTonight: true,
  assistantNeeded: false,
  spot: GuidingTuneSpot(5.5, 3, 58, 170),
  applied: _applied,
  checks: [GuidingTuneCheck('snr_low', value: 6.4)],
);

class _Api implements GuidingTuneClient {
  GuidingTune tune;
  int undos = 0;
  _Api(this.tune);

  @override
  Future<GuidingTune> get() async => tune;

  /// Starts refused for an unverified mount before one goes (item L).
  int refusals = 0;
  int starts = 0;

  @override
  Future<GuidingTune> start({required String assistant}) async {
    starts++;
    if (starts <= refusals) {
      throw const Refusal(
        cause: RefusalCause.mountPositionUnverified,
        reason: 'mount-position-unverified',
        detail: 'Mount position unverified.',
        parameters: {'position_unverified_reason': 'at_home_on_connect'},
        status: 409,
      );
    }
    return tune;
  }

  @override
  Future<void> stop() async {}

  @override
  Future<GuidingTune> undo() async {
    undos++;
    tune = GuidingTune(
      state: 'done',
      readyTonight: true,
      assistantNeeded: false,
      spot: tune.spot,
      applied: const GuidingTuneApplied(exposureMs: 1000, undone: true),
    );
    return tune;
  }

  @override
  void close() {}
}

/// Connected and at Home, its position unverified (item L).
class _Mount extends MountNotifier {
  int confirms = 0;
  @override
  Future<MountStatus?> build() async => MountStatus.fromJson(const {
    'device_id': 'm',
    'name': 'Test mount',
    'state': 'connected',
    'runtime': {
      'state': 'idle',
      'at_home': true,
      'position_unverified': true,
      'position_unverified_reason': 'at_home_on_connect',
    },
  });

  @override
  Future<void> refresh([EquipmentDeviceClient<MountStatus>? client]) async {}

  @override
  Future<bool> confirmHome() async {
    confirms++;
    return true;
  }
}

class _Guider extends GuiderStatusNotifier {
  @override
  Future<GuiderStatus?> build() async => GuiderStatus.fromJson({
    'device_id': 'g',
    'name': 'PHD2',
    'state': 'connected',
    'runtime': {'state': 'stopped'},
  });
}

/// The guide camera with a picture.
class _Live extends GuiderLiveNotifier {
  @override
  GuiderLiveState build() => GuiderLiveState(
    live: const GuiderLive(connected: true, appState: 'Calibrating', hasFrame: true),
    frame: onePixel,
  );
}

Future<_Api> _show(
  WidgetTester tester, {
  required bool standard,
  Size size = const Size(1280, 800),
  GuidingTune tune = _done,
  GuidingStepShow? show,
  OldReading? pictureOld,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _Api(tune);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        guidingTuneApiProvider.overrideWithValue(api),
        guiderStatusProvider.overrideWith(_Guider.new),
        guiderLiveProvider.overrideWith(_Live.new),
        guiderLiveOldProvider.overrideWithValue(pictureOld),
      ],
      child: MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: GuidingStepCard(
              standard: standard,
              show:
                  show ??
                  (standard ? GuidingStepShow.all : GuidingStepShow.whenReady),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return api;
}

void _onScreenAndTappable(WidgetTester tester, Finder f, Size screen) {
  final r = tester.getRect(f);
  expect(
    r.left >= 0 && r.right <= screen.width,
    isTrue,
    reason: '$r off screen',
  );
  expect(
    r.top >= 0 && r.bottom <= screen.height,
    isTrue,
    reason: '$r off screen',
  );
  expect(r.height, greaterThanOrEqualTo(44));
}

void main() {
  test('the summary names the exposure, the Dec mode, backlash and dither', () {
    expect(
      guidingStepSummary(_l10n, _applied),
      'Guiding tuned for this rig: 1 s exposures, Dec north only, '
      'backlash 420 ms, dither in RA only.',
    );
    expect(
      guidingStepSummary(_l10n, const GuidingTuneApplied(exposureMs: 1500)),
      'Guiding tuned for this rig: 1.5 s exposures.',
    );
    expect(
      guidingStepSummary(_l10n, const GuidingTuneApplied(undone: true)),
      _l10n.stepUndone,
    );
  });

  test('a dither that only went back to both axes is a change, in both languages', () {
    final a = GuidingTuneApplied.fromJson(const {
      'dither_ra_only': false,
      'dither_both_axes': true,
      'can_undo': true,
    });
    expect(
      guidingStepSummary(_l10n, a),
      'Guiding tuned for this rig: dither in RA and Dec.',
    );
    expect(
      guidingStepSummary(AppLocalizationsPtBr(), a),
      'Guiagem ajustada para este setup: dither em RA e Dec.',
    );
  });

  test('the summary adds what the guided check measured and set', () {
    expect(
      guidingStepSummary(
        _l10n,
        const GuidingTuneApplied(
          guidedRmsArcsec: 0.84,
          settleArcsec: 2.1,
          raAggressiveness: 0.6,
          decAggressiveness: 0.8,
          ditherMainPx: 7,
          ditherEveryNFrames: 2,
        ),
      ),
      'Guiding tuned for this rig: guided RMS 0.8″, settle 2.1″, '
      'RA aggressiveness 60%, Dec aggressiveness 80%, dither 7 px, '
      'dither every 2 frames.',
    );
    expect(
      guidingStepSummary(
        _l10n,
        const GuidingTuneApplied(ditherEveryNFrames: 1),
      ),
      'Guiding tuned for this rig: dither every frame.',
    );
  });

  test('each check reads as one plain warning line', () {
    expect(
      guidingStepCheckText(
        _l10n,
        const GuidingTuneCheck('guide_rate_set', value: 0.25),
      ),
      contains('0.25× sidereal'),
    );
    expect(
      guidingStepCheckText(
        _l10n,
        const GuidingTuneCheck(
          'calibration_steps_few',
          value: 5,
          suggested: 400,
        ),
      ),
      allOf(contains('only 5 steps'), contains('About 400 ms')),
    );
    expect(
      guidingStepCheckText(
        _l10n,
        const GuidingTuneCheck('calibration_step_set', value: 2000),
      ),
      contains('set to 2000 ms'),
    );
    expect(
      guidingStepCheckText(
        _l10n,
        const GuidingTuneCheck('snr_low', value: 6.4),
      ),
      contains('SNR 6.4'),
    );
    expect(
      guidingStepCheckText(_l10n, const GuidingTuneCheck('new_one')),
      isNull,
    );
  });

  testWidgets(
    'Standard: the done card shows the summary, Undo puts the settings back, Details opens Guider settings',
    (tester) async {
      final api = await _show(tester, standard: true);
      expect(find.text(guidingStepSummary(_l10n, _applied)), findsOneWidget);
      expect(find.textContaining('SNR 6.4'), findsOneWidget);
      expect(find.text(_l10n.stepTipMountBacklash), findsOneWidget);
      expect(
        find.byKey(const Key('guiding-step-calibrate-again')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('guiding-step-run-assistant')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('guiding-step-undo')));
      await tester.pump();
      await tester.pump();
      expect(api.undos, 1);
      expect(find.text(_l10n.stepUndone), findsOneWidget);
      expect(find.byKey(const Key('guiding-step-undo')), findsNothing);

      await tester.tap(find.byKey(const Key('guiding-step-details')));
      await tester.pump();
      await tester.pump();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(GuiderAdvancedPanel), findsOneWidget);
    },
  );

  testWidgets(
    'Simple on a phone: the summary, Undo and Details fit 390×844 and Details opens the same page',
    (tester) async {
      const phone = Size(390, 844);
      await _show(tester, standard: false, size: phone);
      final summary = find.byKey(const Key('guiding-step-summary'));
      expect(summary, findsOneWidget);
      final r = tester.getRect(summary);
      expect(r.right <= phone.width && r.bottom <= phone.height, isTrue);
      _onScreenAndTappable(
        tester,
        find.byKey(const Key('guiding-step-undo')),
        phone,
      );
      _onScreenAndTappable(
        tester,
        find.byKey(const Key('guiding-step-details')),
        phone,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('guiding-step-details')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(Dialog), findsNothing, reason: 'a page, not a dialog');
      expect(find.byType(GuiderAdvancedPanel), findsOneWidget);
    },
  );

  testWidgets(
    'Simple on a phone: the guided check shows as part 4 while it guides',
    (tester) async {
      const phone = Size(390, 844);
      await _show(
        tester,
        standard: false,
        size: phone,
        show: GuidingStepShow.untilReady,
        tune: const GuidingTune(
          state: 'checking',
          assistantThisRun: true,
          spot: GuidingTuneSpot(5.5, 3, 58, 170),
        ),
      );
      expect(find.text(_l10n.gsPart4), findsOneWidget);
      expect(find.text(_l10n.gsChecking), findsOneWidget);
      _onScreenAndTappable(
        tester,
        find.byKey(const Key('guiding-step-stop')),
        phone,
      );
      expect(tester.takeException(), isNull);
    },
  );

  // 2026-12-19 rig night: calibration and the Guiding Assistant take minutes;
  // the guide camera's picture shows meanwhile, and Standard has Live's button.
  for (final standard in [true, false]) {
    testWidgets(
      '${standard ? 'Standard' : 'Simple'}: the guide picture shows while the step runs',
      (tester) async {
        await _show(
          tester,
          standard: standard,
          show: GuidingStepShow.all,
          tune: const GuidingTune(
            state: 'calibrating',
            spot: GuidingTuneSpot(5.5, 3, 58, 170),
          ),
        );
        expect(find.byKey(const Key('guiding-step-guide-picture')), findsOneWidget);
        // Calibrating: the calibration plot, not yet the guide graph.
        expect(find.byKey(const Key('guiding-step-calibration-plot')), findsOneWidget);
        expect(find.byKey(const Key('guiding-step-guide-graph')), findsNothing);
        expect(
          find.byKey(const Key('guiding-step-guide-camera')),
          standard ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the guide picture of a running step is the LAST while the guider does not answer', (tester) async {
    for (final old in [null, OldReading.readFailed]) {
      await _show(
        tester,
        standard: false,
        show: GuidingStepShow.all,
        tune: const GuidingTune(state: 'calibrating', spot: GuidingTuneSpot(5.5, 3, 58, 170)),
        pictureOld: old,
      );
      expect(find.text('LAST'), old == null ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('the guided check shows the calibration and the guide graph with its RMS', (tester) async {
    await _show(
      tester,
      standard: true,
      show: GuidingStepShow.all,
      tune: const GuidingTune(
        state: 'checking',
        assistantThisRun: true,
        spot: GuidingTuneSpot(5.5, 3, 58, 170),
      ),
    );
    expect(find.byKey(const Key('guiding-step-calibration-plot')), findsOneWidget);
    expect(find.byKey(const Key('guiding-step-guide-graph')), findsOneWidget);
    expect(find.byKey(const Key('guiding-step-rms')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Standard on a wide window lays the running step out in one screen', (tester) async {
    await _show(
      tester,
      standard: true,
      size: const Size(1600, 1000),
      show: GuidingStepShow.all,
      tune: const GuidingTune(
        state: 'checking',
        assistantThisRun: true,
        spot: GuidingTuneSpot(5.5, 3, 58, 170),
      ),
    );
    expect(find.byKey(const Key('guiding-step-wide')), findsOneWidget);
    final stop = tester.getRect(find.byKey(const Key('guiding-step-stop')));
    final picture = tester.getRect(find.byKey(const Key('guiding-step-guide-picture')));
    final graph = tester.getRect(find.byKey(const Key('guiding-step-guide-graph')));
    final plot = tester.getRect(find.byKey(const Key('guiding-step-calibration-plot')));
    expect(picture.left, greaterThan(stop.right), reason: 'picture beside the steps');
    expect(graph.left, greaterThan(plot.right), reason: 'plot and graph side by side');
    expect(graph.bottom, lessThanOrEqualTo(1000), reason: 'all in the window');
    expect(tester.takeException(), isNull);
  });

  // Item L — the move to the spot is refused for an unverified mount: the
  // card asks "Is the mount at Home?" and starts once more after a yes.
  testWidgets('a start refused for an unverified mount asks, and Yes starts it again', (
    tester,
  ) async {
    final api = _Api(
      const GuidingTune(state: 'idle', spot: GuidingTuneSpot(5.5, 3, 58, 170)),
    )..refusals = 1;
    final mount = _Mount();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          guidingTuneApiProvider.overrideWithValue(api),
          guiderStatusProvider.overrideWith(_Guider.new),
          mountProvider.overrideWith(() => mount),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                ref.watch(guidingTuneProvider);
                return TextButton(
                  key: const Key('go'),
                  onPressed: () => GuidingStepCard.askThenStart(
                    context,
                    ref,
                    assistant: 'auto',
                  ),
                  child: const Text('go'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('go')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guiding-step-ask-move')));
    await tester.pumpAndSettle();

    expect(find.text(_l10n.homeAskTitle), findsOneWidget);
    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();
    expect(mount.confirms, 1);
    expect(api.starts, 2, reason: 'started again after the yes');
  });

  testWidgets('a yes starts it again after the card that asked is gone', (
    tester,
  ) async {
    final api = _Api(
      const GuidingTune(state: 'idle', spot: GuidingTuneSpot(5.5, 3, 58, 170)),
    )..refusals = 1;
    final card = ValueNotifier(true);
    addTearDown(card.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          guidingTuneApiProvider.overrideWithValue(api),
          guiderStatusProvider.overrideWith(_Guider.new),
          mountProvider.overrideWith(_Mount.new),
        ],
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: card,
              builder: (_, shown, _) => !shown
                  ? const SizedBox()
                  : Consumer(
                      builder: (context, ref, _) {
                        ref.watch(guidingTuneProvider);
                        return TextButton(
                          key: const Key('go'),
                          onPressed: () => GuidingStepCard.askThenStart(
                            context,
                            ref,
                            assistant: 'auto',
                          ),
                          child: const Text('go'),
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('go')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guiding-step-ask-move')));
    await tester.pumpAndSettle();
    card.value = false;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-ask-yes')));
    await tester.pumpAndSettle();
    expect(api.starts, 2);
  });
}
